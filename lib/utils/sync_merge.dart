import 'dart:io';

import 'package:pica_comic/foundation/log.dart';
import 'package:sqlite3/sqlite3.dart';

/// 多设备同步的合并工具。
///
/// 旧版的 WebDAV 同步是"整库覆盖"：下载时直接用备份里的
/// `local_favorite.db` 覆盖本机，导致"两台手机各自收藏、各自上传"时
/// 必然互相覆盖丢失数据。
///
/// 这里提供按条目合并的实现：以 (target, type) 为主键做并集，
/// 同一条目保留 `time` 较新的那条记录；文件夹（SQLite 表）也做并集。
/// 这样 A 机收藏的、B 机没收藏的，合并后两边都会保留。
class SyncMerge {
  /// 最近一次收藏合并实际新增/更新的条目数。
  /// 用于决定合并后是否需要把结果回传服务器（0 表示本机已是超集）。
  static int lastMergedCount = 0;

  /// 表名不是收藏文件夹，需要单独处理。
  ///
  /// - `folder_sync` / `folder_order`：文件夹元数据
  /// - `deleted_items`：删除墓碑（记录用户删掉了哪些收藏）
  static const Set<String> _metaTables = {
    'folder_sync',
    'folder_order',
    'deleted_items',
  };

  /// 删除墓碑表名。
  static const String _tombstoneTable = 'deleted_items';

  /// 收藏表的标准列（旧版本可能缺部分列，这里统一按需补齐）。
  static const List<String> _favoriteColumns = [
    'target',
    'name',
    'author',
    'type',
    'tags',
    'cover_path',
    'time',
    'last_update_time',
    'has_new_update',
    'last_check_time',
    'display_order',
  ];

  /// 合并两个收藏数据库。
  ///
  /// [localPath]   - 本机数据库（作为合并基准，合并结果写回它）
  /// [backupPath]  - 备份（从 WebDAV 下载下来的）数据库
  ///
  /// 返回被新增/更新的条目数。返回 0 表示没有任何变化。
  static int mergeFavoriteDb({
    required String localPath,
    required String backupPath,
  }) {
    if (!File(backupPath).existsSync()) {
      return 0;
    }
    if (!File(localPath).existsSync()) {
      // 本机没有收藏库，直接把备份拿来用即可。
      File(backupPath).copySync(localPath);
      return -1; // -1 表示"整体采用备份"
    }

    Database? localDb;
    Database? backupDb;
    var changed = 0;
    try {
      localDb = sqlite3.open(localPath);
      backupDb = sqlite3.open(backupPath);
      // 主 isolate 可能正好有一次写入（防抖提交）在跑，给 5 秒宽限，
      // 避免直接抛 SQLITE_BUSY 让整轮合并失败。
      localDb.execute('PRAGMA busy_timeout = 5000;');

      final backupTables = _tables(backupDb);
      final localTables = _tables(localDb);

      // 0. 先把双方的「删除墓碑」合并起来，再读回合并后的完整墓碑表。
      //
      // 顺序很关键：必须先有墓碑，后面「补条目」时才知道哪些是**用户已经删掉的**、
      // 绝不能从备份里补回来。否则就是「删了又回来，怎么都删不掉」。
      changed += _mergeTombstones(localDb, backupDb);
      final tombstones = _readTombstones(localDb);

      // 1. 应用墓碑：本机还留着的、已经被删掉的条目 -> 清掉。
      //    （比如 A 机删了并上传，B 机下载时就要把自己这份也删掉。）
      final applied = _applyTombstones(localDb, tombstones);
      changed += applied;
      // 墓碑是"隐形"的（不进 UI），出问题时从日志判断它有没有生效。
      if (tombstones.isNotEmpty || applied > 0) {
        LogManager.addLog(
            LogLevel.info,
            "SyncMerge",
            "tombstones: total=${tombstones.length}, deleted=$applied, "
                "backupHasTable=${backupTables.contains(_tombstoneTable)}");
      }

      // 2. 文件夹并集：备份里有、本机没有的文件夹 -> 建表
      for (final table in backupTables) {
        if (_metaTables.contains(table)) continue;
        if (!localTables.contains(table)) {
          _createFavoriteTable(localDb, table);
        }
      }

      // 3. 逐表合并条目（跳过已被墓碑标记删掉的）
      for (final table in backupTables) {
        if (_metaTables.contains(table)) continue;
        if (!_tables(localDb).contains(table)) {
          _createFavoriteTable(localDb, table);
        }
        changed += _mergeTable(localDb, backupDb, table, tombstones);
      }

      // 4. folder_order 并集（保留已有顺序，缺失的补 0）
      if (backupTables.contains('folder_order')) {
        _mergeFolderOrder(localDb, backupDb);
      }
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "SyncMerge", "mergeFavoriteDb failed: $e\n$s");
      // 必须往上抛，不能吞掉。
      //
      // 调用方（importData）会据此返回 false，上传侧（Webdav._uploadInternal）
      // 才会把 mergeOk 置为 false 并**保留服务器上的旧备份**。
      // 若在这里静默返回部分计数，上传侧会误判「合并成功」，
      // 进而删掉唯一的回滚点、再拿一份可能不完整的本机数据覆盖服务器 ——
      // 那是真正的数据丢失。
      rethrow;
    } finally {
      backupDb?.dispose();
      localDb?.dispose();
    }
    return changed;
  }

  /// 合并单张表，返回新增/更新条数。
  ///
  /// [tombstones] 是合并后的删除墓碑表；命中墓碑的条目会被**跳过**，
  /// 否则用户删掉的东西会被备份原样搬回来。
  static int _mergeTable(Database localDb, Database backupDb, String table,
      Map<String, String> tombstones) {
    var count = 0;
    final rows = backupDb.select('select * from "$table";');
    // 备份里的列可能比本机少，先对齐列。
    _ensureColumns(localDb, table);

    for (final row in rows) {
      final target = row['target'] as String?;
      final type = row['type'] as int?;
      if (target == null || type == null) continue;

      final rowTime = row['time'] as String?;
      final tombstoneTime = tombstones[_tombstoneKey(table, target, type)];
      if (_tombstoneWins(tombstoneTime, rowTime)) {
        // 这条被删过，且删除时间不早于它的收藏时间 -> 用户是真心要删，
        // 不要从备份里补回来。
        continue;
      }
      if (tombstoneTime != null && tombstoneTime.isNotEmpty) {
        // 条目比墓碑新 -> 用户删掉之后又重新收藏了，撤销这条墓碑，
        // 免得它一直挂着、下次合并又把条目误删。
        _deleteTombstone(localDb, table, target, type);
      }

      // 本机已有的同一条目
      final exist = localDb.select(
        'select * from "$table" where target == ? and type == ?;',
        [target, type],
      );

      if (exist.isEmpty) {
        // 本机没有 -> 直接插入（补上所有列，缺的给 null / 默认值）
        _insertRow(localDb, table, row);
        count++;
        continue;
      }

      // 两边都有 -> 保留 time 较新的
      // 注意：绝不能因为 time 为空就误判为更旧而丢弃备份数据
      final localTime = exist.first['time'] as String?;
      if (_isNewer(rowTime, localTime)) {
        _updateRow(localDb, table, row);
        count++;
      }
    }
    return count;
  }

  /// 墓碑表的唯一键：文件夹 + target + type。
  static String _tombstoneKey(String folder, String target, int type) {
    return "$folder\u0000$target\u0000$type";
  }

  /// 删除墓碑是否应该压过条目（即：删除是否算数）。
  ///
  /// 判据是「谁更晚」：
  /// - 墓碑比条目新 → 用户先收藏、后删除 → 删除生效，条目不该存在；
  /// - 条目比墓碑新 → 用户删掉之后又重新收藏了 → 保留条目。
  ///
  /// 时间相同时按「删除优先」（同一秒内删除，视为用户最终意图是删）。
  ///
  /// 比较前先把两侧统一归一化成 epoch 毫秒（见 [_toEpochMs]）。直接按字符串
  /// 比较是错的：收藏条目的 `time` 是本机本地时间 "yyyy-MM-dd HH:mm:ss"，
  /// 跨时区设备（比如 UTC+8 和 UTC+0）相差 8 小时，会把「刚删的」判成
  /// 「比条目还旧」，出现「删了加不回来」或「删了又回来」。
  static bool _tombstoneWins(String? tombstoneTime, String? itemTime) {
    if (tombstoneTime == null || tombstoneTime.isEmpty) return false;
    if (itemTime == null || itemTime.isEmpty) return true;
    final t = _toEpochMs(tombstoneTime);
    final i = _toEpochMs(itemTime);
    // 墓碑时间解析不出来时保守处理：不删（宁可留着，也不要误删）。
    if (t == null) return false;
    // 条目时间解析不出来时按原逻辑处理：删除优先。
    if (i == null) return true;
    return t >= i;
  }

  /// 把时间字符串归一化成 epoch 毫秒，兼容两种历史格式：
  ///
  /// - 纯数字：epoch 毫秒。新写入的墓碑用这个（`DateTime.now().millisecondsSinceEpoch`），
  ///   带时区语义，跨设备无歧义。
  /// - `yyyy-MM-dd HH:mm:ss`：本机本地时间。旧墓碑和收藏条目的 `time` 是这种，
  ///   按本地时区解析成绝对时刻。
  static int? _toEpochMs(String s) {
    if (s.isEmpty) return null;
    if (RegExp(r'^\d+$').hasMatch(s)) {
      return int.tryParse(s);
    }
    // DateTime.parse 对 "yyyy-MM-dd HH:mm:ss" 也接受（空格分隔），
    // 没有时区后缀时按本地时间解释，正是我们想要的。
    return DateTime.tryParse(s)?.millisecondsSinceEpoch;
  }

  /// 把备份里的墓碑并进本机（同一个键取较新的删除时间），返回实际变化数。
  static int _mergeTombstones(Database localDb, Database backupDb) {
    if (!_tables(backupDb).contains(_tombstoneTable)) {
      // 老备份没有墓碑表，直接跳过。
      return 0;
    }
    if (!_tables(localDb).contains(_tombstoneTable)) {
      _createTombstoneTable(localDb);
    }
    var count = 0;
    try {
      final rows = backupDb.select('select * from "$_tombstoneTable";');
      for (final row in rows) {
        final folder = row['folder'] as String?;
        final target = row['target'] as String?;
        final type = row['type'] as int?;
        if (folder == null || target == null || type == null) continue;
        final time = row['deleted_time'] as String?;

        final exist = localDb.select(
          'select * from "$_tombstoneTable" '
          'where folder == ? and target == ? and type == ?;',
          [folder, target, type],
        );
        if (exist.isEmpty) {
          localDb.execute(
            'insert or replace into "$_tombstoneTable" '
            '(folder, target, type, deleted_time) values (?, ?, ?, ?);',
            [folder, target, type, time],
          );
          count++;
        } else {
          final localTime = exist.first['deleted_time'] as String?;
          if (_isNewer(time, localTime)) {
            localDb.execute(
              'update "$_tombstoneTable" set deleted_time = ? '
              'where folder == ? and target == ? and type == ?;',
              [time, folder, target, type],
            );
            count++;
          }
        }
      }
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "SyncMerge", "mergeTombstones failed: $e\n$s");
    }
    return count;
  }

  /// 删除单条墓碑（条目被重新收藏时撤销）。
  static void _deleteTombstone(
      Database db, String folder, String target, int type) {
    try {
      db.execute(
        'delete from "$_tombstoneTable" '
        'where folder == ? and target == ? and type == ?;',
        [folder, target, type],
      );
    } catch (e) {
      // 表可能不存在，忽略。
    }
  }

  /// 读出本机全部墓碑，返回 `键 -> 删除时间`。
  static Map<String, String> _readTombstones(Database localDb) {
    final res = <String, String>{};
    if (!_tables(localDb).contains(_tombstoneTable)) return res;
    try {
      for (final row in localDb.select('select * from "$_tombstoneTable";')) {
        final folder = row['folder'] as String?;
        final target = row['target'] as String?;
        final type = row['type'] as int?;
        final time = row['deleted_time'] as String?;
        if (folder == null || target == null || type == null) continue;
        res[_tombstoneKey(folder, target, type)] = time ?? "";
      }
    } catch (e) {
      // 表结构异常时按「没有墓碑」处理，不影响正常合并。
    }
    return res;
  }

  /// 把墓碑应用到本机：本机还留着的、已经被删掉的条目清掉。返回删除条数。
  static int _applyTombstones(Database localDb, Map<String, String> tombstones) {
    if (tombstones.isEmpty) return 0;
    var count = 0;
    final localTables = _tables(localDb).toSet();
    for (final entry in tombstones.entries) {
      final parts = entry.key.split("\u0000");
      if (parts.length != 3) continue;
      final folder = parts[0];
      final target = parts[1];
      final type = int.tryParse(parts[2]);
      if (type == null) continue;
      if (!localTables.contains(folder)) continue;
      try {
        final exist = localDb.select(
          'select time from "$folder" where target == ? and type == ?;',
          [target, type],
        );
        if (exist.isEmpty) continue;
        // 删掉之后又重新收藏的，不能删（条目比墓碑新）。
        //
        // 同时把这条墓碑撤销掉：条目已经比它新，墓碑就没有意义了，
        // 留着只会一直参与后续每一轮比对 —— 万一将来条目的 time 被
        // 别的逻辑改小（比如批量刷新更新时间），它就会突然生效、
        // 把用户还在的收藏删掉。这里顺手清掉，属于自愈。
        if (!_tombstoneWins(entry.value, exist.first['time'] as String?)) {
          _deleteTombstone(localDb, folder, target, type);
          continue;
        }
        localDb.execute(
          'delete from "$folder" where target == ? and type == ?;',
          [target, type],
        );
        count++;
      } catch (e) {
        // 单条失败不影响其它条目。
      }
    }
    return count;
  }

  static void _createTombstoneTable(Database db) {
    db.execute('''
      create table if not exists "$_tombstoneTable"(
        folder text,
        target text,
        type int,
        deleted_time TEXT,
        primary key (folder, target, type)
      );
    ''');
  }

  /// a 是否比 b 新。
  ///
  /// **不能直接字符串比较**：墓碑有两种历史格式并存 —— 旧版本写的是
  /// `yyyy-MM-dd HH:mm:ss`，新版本写的是 epoch 毫秒。按字典序比时
  /// `"2026-12-05 10:00:00" > "1764xxxxxxxxx"` 恒成立（'2' > '1'），
  /// 于是一台设备上更新的 epoch 墓碑会被另一台设备的旧格式墓碑覆盖成更早的时间，
  /// 后续合并就判不出"用户是真心要删"，删掉的条目会被复活。
  ///
  /// 所以两边都先归一化成 epoch 毫秒再比；解析不出来时退回字符串比较
  /// （同格式下与原来等价）。
  static bool _isNewer(String? a, String? b) {
    if (a == null || a.isEmpty) return false;
    if (b == null || b.isEmpty) return true;
    final ea = _toEpochMs(a);
    final eb = _toEpochMs(b);
    if (ea != null && eb != null) {
      return ea > eb;
    }
    return a.compareTo(b) > 0;
  }

  static void _insertRow(Database db, String table, Row row) {
    final cols = <String>[];
    final placeholders = <String>[];
    final values = <Object?>[];
    for (final col in _favoriteColumns) {
      cols.add(col);
      placeholders.add('?');
      values.add(row.keys.contains(col) ? row[col] : null);
    }
    // 保证 display_order 不为 null（旧数据可能缺失）
    final orderIndex = _favoriteColumns.indexOf('display_order');
    if (values[orderIndex] == null) {
      values[orderIndex] = _nextOrder(db, table);
    }
    db.execute(
      'insert or replace into "$table" (${cols.join(",")}) '
      'values (${placeholders.join(",")});',
      values,
    );
  }

  static void _updateRow(Database db, String table, Row row) {
    final sets = <String>[];
    final values = <Object?>[];
    for (final col in _favoriteColumns) {
      if (col == 'target' || col == 'type') continue;
      if (!row.keys.contains(col)) continue;
      sets.add('$col = ?');
      values.add(row[col]);
    }
    if (sets.isEmpty) return;
    values.add(row['target']);
    values.add(row['type']);
    db.execute(
      'update "$table" set ${sets.join(",")} '
      'where target == ? and type == ?;',
      values,
    );
  }

  static int _nextOrder(Database db, String table) {
    final r = db.select('select max(display_order) as m from "$table";');
    final m = r.isEmpty ? null : r.first['m'] as int?;
    return (m ?? 0) + 1;
  }

  static void _mergeFolderOrder(Database localDb, Database backupDb) {
    try {
      final rows = backupDb.select('select * from folder_order;');
      for (final row in rows) {
        final name = row['folder_name'];
        if (name == null) continue;
        // 本机已有顺序就不覆盖，只补缺失的
        final exist = localDb.select(
          'select * from folder_order where folder_name == ?;',
          [name],
        );
        if (exist.isEmpty) {
          localDb.execute(
            'insert or replace into folder_order (folder_name, order_value) '
            'values (?, ?);',
            [name, row['order_value'] ?? 0],
          );
        }
      }
    } catch (e) {
      // folder_order 表可能不存在，忽略
    }
  }

  static List<String> _tables(Database db) {
    return db
        .select("SELECT name FROM sqlite_master WHERE type='table';")
        .map((e) => e['name'] as String)
        .toList();
  }

  static void _createFavoriteTable(Database db, String name) {
    db.execute('''
      create table if not exists "$name"(
        target text,
        name TEXT,
        author TEXT,
        type int,
        tags TEXT,
        cover_path TEXT,
        time TEXT,
        last_update_time TEXT DEFAULT NULL,
        has_new_update INTEGER DEFAULT 0,
        last_check_time INTEGER DEFAULT NULL,
        display_order int,
        primary key (target, type)
      );
    ''');
  }

  /// 补齐旧版本缺失的列，避免 insert 时列不存在。
  static void _ensureColumns(Database db, String table) {
    final cols = db
        .select('PRAGMA table_info("$table");')
        .map((e) => e['name'] as String)
        .toSet();
    if (!cols.contains('last_update_time')) {
      db.execute(
          'ALTER TABLE "$table" ADD COLUMN last_update_time TEXT DEFAULT NULL;');
    }
    if (!cols.contains('has_new_update')) {
      db.execute(
          'ALTER TABLE "$table" ADD COLUMN has_new_update INTEGER DEFAULT 0;');
    }
    if (!cols.contains('last_check_time')) {
      db.execute(
          'ALTER TABLE "$table" ADD COLUMN last_check_time INTEGER DEFAULT NULL;');
    }
    if (!cols.contains('display_order')) {
      db.execute('ALTER TABLE "$table" ADD COLUMN display_order int;');
    }
  }

  /// 合并 comic_source 目录：本机已有的文件保留，备份里新增的补进去。
  ///
  /// 返回新增文件数。
  static int mergeComicSource({
    required String localDir,
    required String backupDir,
  }) {
    final backup = Directory(backupDir);
    if (!backup.existsSync()) return 0;
    final local = Directory(localDir);
    if (!local.existsSync()) {
      local.createSync(recursive: true);
    }
    var count = 0;
    for (final entity in backup.listSync(recursive: true)) {
      if (entity is! File) continue;
      final relative = entity.path
          .substring(backup.path.length)
          .replaceFirst(RegExp(r'^[\\/]+'), '');
      final targetFile = File('${local.path}/$relative');
      if (!targetFile.existsSync()) {
        targetFile.parent.createSync(recursive: true);
        entity.copySync(targetFile.path);
        count++;
      }
    }
    return count;
  }

  /// 合并目录（用于 chapter_comments / comic_comments / local_add_comic / download）。
  ///
  /// 这是纯文件目录，按相对路径补充，本机已有的不覆盖。
  static int mergeDirectory({
    required String localDir,
    required String backupDir,
  }) {
    return mergeComicSource(localDir: localDir, backupDir: backupDir);
  }

  /// 合并 cookie 数据库。
  ///
  /// 旧实现是 `copySync` 整库覆盖 —— 换机/多设备时会把本机刚登录好的
  /// 账号直接冲掉，或者把 A 机的会话写到 B 机。这里改为按主键
  /// `(name, domain, path)` 做并集：两边都有的取 `expires` 更晚的那份，
  /// 本机独有的原样保留。
  ///
  /// **本机删过的 cookie 不会被补回来**：本机的 `deleted_cookies` 表记录着
  /// 用户主动退出登录的条目，命中就跳过。否则「退出了，同步一下又自己登上了」。
  ///
  /// 注意墓碑**不跨设备合并**：A 机退出登录不应该把 B 机的账号也踢掉。
  /// 所以这里只读本机的墓碑，不把备份里的墓碑搬进来。
  ///
  /// 返回新增/更新的条数。
  static int mergeCookiesDb({
    required String localPath,
    required String backupPath,
  }) {
    if (!File(backupPath).existsSync()) return 0;
    if (!File(localPath).existsSync()) {
      // 本机没有 cookie 库，直接用备份。
      File(backupPath).copySync(localPath);
      return -1;
    }
    Database? localDb;
    Database? backupDb;
    var count = 0;
    try {
      localDb = sqlite3.open(localPath);
      backupDb = sqlite3.open(backupPath);
      // 同 mergeFavoriteDb：给可能的并发写留出等待窗口。
      localDb.execute('PRAGMA busy_timeout = 5000;');
      localDb.execute('''
        CREATE TABLE IF NOT EXISTS cookies (
          name TEXT NOT NULL,
          value TEXT NOT NULL,
          domain TEXT NOT NULL,
          path TEXT,
          expires INTEGER,
          secure INTEGER,
          httpOnly INTEGER,
          PRIMARY KEY (name, domain, path)
        );
      ''');
      localDb.execute('''
        CREATE TABLE IF NOT EXISTS deleted_cookies (
          name TEXT NOT NULL,
          domain TEXT NOT NULL,
          path TEXT,
          PRIMARY KEY (name, domain, path)
        );
      ''');
      final backupTables = _tables(backupDb);
      if (!backupTables.contains('cookies')) return 0;
      for (final row in backupDb.select('select * from cookies;')) {
        final name = row['name'];
        final domain = row['domain'];
        if (name == null || domain == null) continue;
        final path = row['path'];
        // 本机退出登录过的，不要从备份补回来。
        final tomb = localDb.select(
          'select 1 from deleted_cookies '
          'where name == ? and domain == ? and path is ?;',
          [name, domain, path],
        );
        if (tomb.isNotEmpty) continue;
        // 主键里的 path 可能为 NULL，SQLite 里 NULL 不参与相等比较，
        // 必须用 `is` 才能正确命中。
        final exist = localDb.select(
          'select * from cookies where name == ? and domain == ? and path is ?;',
          [name, domain, path],
        );
        if (exist.isEmpty) {
          _insertCookie(localDb, row);
          count++;
          continue;
        }
        final localExpires = exist.first['expires'] as int?;
        final backupExpires = row['expires'] as int?;
        // 取更晚过期的那个；都为空时保留本机。
        if (backupExpires != null &&
            (localExpires == null || backupExpires > localExpires)) {
          localDb.execute(
            'update cookies set value = ?, expires = ?, secure = ?, httpOnly = ? '
            'where name == ? and domain == ? and path is ?;',
            [
              row['value'],
              backupExpires,
              row['secure'],
              row['httpOnly'],
              name,
              domain,
              path,
            ],
          );
          count++;
        }
      }
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "SyncMerge", "mergeCookiesDb failed: $e\n$s");
      // 同 mergeFavoriteDb：失败必须让上层知道，不能静默当作成功。
      rethrow;
    } finally {
      backupDb?.dispose();
      localDb?.dispose();
    }
    return count;
  }

  static void _insertCookie(Database db, Row row) {
    db.execute(
      'insert or replace into cookies (name, value, domain, path, expires, secure, httpOnly) '
      'values (?, ?, ?, ?, ?, ?, ?);',
      [
        row['name'],
        row['value'],
        row['domain'],
        row['path'],
        row['expires'],
        row['secure'],
        row['httpOnly'],
      ],
    );
  }
}
