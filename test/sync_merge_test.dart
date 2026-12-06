import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/utils/sync_merge.dart';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

/// `SyncMerge` 的行为测试。
///
/// WebDAV 同步改成增量合并之后，"合并逻辑对不对" 是整件事里唯一没法靠
/// `flutter build` 证明的部分 —— 编译通过只能说明语法没写错。这里用两个
/// 真实的 sqlite 文件模拟"本机"和"从服务器下载的备份"，把合并语义钉死：
///
///   1. 并集：两边各自新增的条目，合并后都在
///   2. 时间：同一条目保留 `time` 更新的那份
///   3. 墓碑：删掉的东西不能被备份搬回来（这是最容易被写错的）
///   4. 墓碑时效：删掉之后又重新收藏的，要保留并撤销墓碑
///   5. 文件夹：备份里新增的收藏夹要建出来
///   6. 跨格式墓碑时间：epoch 毫秒 与 `yyyy-MM-dd HH:mm:ss` 混存时比较要对
///   7. cookie：按主键并集，本机退出登录过的不能被补回来
void main() {
  setUpAll(() {
    // 单元测试跑在 dart VM 上，没有 Flutter 插件的 `sqlite3_flutter_libs`，
    // 需要自己把系统 libsqlite3 挂给 package:sqlite3。
    // 只处理 Linux：CI 跑在 ubuntu 上，默认会去找 `libsqlite3.so`，
    // 有些镜像只装了带版本号的 `libsqlite3.so.0`，两个都试一遍。
    // macOS 自带 `/usr/lib/libsqlite3.dylib`，package:sqlite3 的默认逻辑就能找到。
    if (Platform.isLinux) {
      open.overrideFor(OperatingSystem.linux, () {
        for (final name in ['libsqlite3.so', 'libsqlite3.so.0']) {
          try {
            return DynamicLibrary.open(name);
          } catch (_) {
            // 试下一个
          }
        }
        throw StateError('libsqlite3 not found (apt install libsqlite3-dev)');
      });
    }
  });

  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('sync_merge_test');
  });

  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  // ---------------------------------------------------------------- helpers

  String favoriteTableDdl(String name) => '''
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
  ''';

  /// 建一个结构跟 App 一致的收藏库。
  Database newFavoriteDb(String fileName, {List<String> folders = const ['default']}) {
    final db = sqlite3.open('${tmp.path}/$fileName');
    for (final folder in folders) {
      db.execute(favoriteTableDdl(folder));
    }
    db.execute('create table if not exists folder_order '
        '(folder_name TEXT primary key, order_value int);');
    db.execute('create table if not exists deleted_items '
        '(folder text, target text, type int, deleted_time TEXT, '
        'primary key (folder, target, type));');
    return db;
  }

  void addFavorite(
    Database db,
    String target, {
    String folder = 'default',
    int type = 0,
    String? time,
    String? name,
  }) {
    db.execute(
      'insert or replace into "$folder" '
      '(target, name, author, type, tags, cover_path, time, display_order) '
      'values (?, ?, ?, ?, ?, ?, ?, ?);',
      [target, name ?? 'name-$target', 'author', type, '', '', time, 0],
    );
  }

  void addTombstone(
    Database db,
    String target, {
    String folder = 'default',
    int type = 0,
    required String deletedTime,
  }) {
    db.execute(
      'insert or replace into deleted_items (folder, target, type, deleted_time) '
      'values (?, ?, ?, ?);',
      [folder, target, type, deletedTime],
    );
  }

  List<String> favoritesOf(String path, {String folder = 'default'}) {
    final db = sqlite3.open(path);
    try {
      return db
          .select('select target from "$folder" order by target;')
          .map((e) => e['target'] as String)
          .toList();
    } finally {
      db.dispose();
    }
  }

  String? nameOf(String path, String target, {String folder = 'default'}) {
    final db = sqlite3.open(path);
    try {
      final rows = db.select(
        'select name from "$folder" where target == ?;',
        [target],
      );
      return rows.isEmpty ? null : rows.first['name'] as String?;
    } finally {
      db.dispose();
    }
  }

  String? tombstoneTimeOf(String path, String target) {
    final db = sqlite3.open(path);
    try {
      final rows = db.select(
        'select deleted_time from deleted_items where target == ?;',
        [target],
      );
      return rows.isEmpty ? null : rows.first['deleted_time'] as String?;
    } finally {
      db.dispose();
    }
  }

  // ------------------------------------------------------------------ tests

  test('并集：两边各自新增的条目合并后都在', () {
    final local = newFavoriteDb('local.db');
    addFavorite(local, 'a', time: '2026-12-01 10:00:00');
    local.dispose();

    final backup = newFavoriteDb('backup.db');
    addFavorite(backup, 'b', time: '2026-12-01 11:00:00');
    backup.dispose();

    final changed = SyncMerge.mergeFavoriteDb(
      localPath: '${tmp.path}/local.db',
      backupPath: '${tmp.path}/backup.db',
    );

    expect(favoritesOf('${tmp.path}/local.db'), ['a', 'b']);
    expect(changed, 1, reason: '只有 b 是新增的');
  });

  test('时间：同一条目保留 time 更新的那份', () {
    final local = newFavoriteDb('local.db');
    addFavorite(local, 'a', time: '2026-12-01 10:00:00', name: 'old');
    local.dispose();

    final backup = newFavoriteDb('backup.db');
    addFavorite(backup, 'a', time: '2026-12-01 12:00:00', name: 'new');
    backup.dispose();

    SyncMerge.mergeFavoriteDb(
      localPath: '${tmp.path}/local.db',
      backupPath: '${tmp.path}/backup.db',
    );

    expect(nameOf('${tmp.path}/local.db', 'a'), 'new');
  });

  test('时间：本机更新时不被备份的旧数据覆盖', () {
    final local = newFavoriteDb('local.db');
    addFavorite(local, 'a', time: '2026-12-01 12:00:00', name: 'local-new');
    local.dispose();

    final backup = newFavoriteDb('backup.db');
    addFavorite(backup, 'a', time: '2026-12-01 10:00:00', name: 'backup-old');
    backup.dispose();

    final changed = SyncMerge.mergeFavoriteDb(
      localPath: '${tmp.path}/local.db',
      backupPath: '${tmp.path}/backup.db',
    );

    expect(nameOf('${tmp.path}/local.db', 'a'), 'local-new');
    expect(changed, 0);
  });

  test('墓碑：本机删掉的条目不会被备份搬回来', () {
    final local = newFavoriteDb('local.db');
    // 12:00 收藏、14:00 删除
    addTombstone(local, 'x', deletedTime: '2026-12-01 14:00:00');
    local.dispose();

    final backup = newFavoriteDb('backup.db');
    addFavorite(backup, 'x', time: '2026-12-01 12:00:00');
    backup.dispose();

    SyncMerge.mergeFavoriteDb(
      localPath: '${tmp.path}/local.db',
      backupPath: '${tmp.path}/backup.db',
    );

    expect(favoritesOf('${tmp.path}/local.db'), isEmpty,
        reason: '14:00 删的，12:00 收藏的那条不能复活');
  });

  test('墓碑：删掉之后又重新收藏的，保留并撤销墓碑', () {
    final local = newFavoriteDb('local.db');
    addFavorite(local, 'x', time: '2026-12-01 15:00:00');
    addTombstone(local, 'x', deletedTime: '2026-12-01 14:00:00');
    local.dispose();

    final backup = newFavoriteDb('backup.db');
    addFavorite(backup, 'x', time: '2026-12-01 12:00:00');
    backup.dispose();

    SyncMerge.mergeFavoriteDb(
      localPath: '${tmp.path}/local.db',
      backupPath: '${tmp.path}/backup.db',
    );

    expect(favoritesOf('${tmp.path}/local.db'), ['x'],
        reason: '15:00 重新收藏比 14:00 的删除更新，条目要留着');
    expect(tombstoneTimeOf('${tmp.path}/local.db', 'x'), isNull,
        reason: '墓碑要撤销，否则下一轮合并又会把条目删掉');
  });

  test('墓碑：备份里的删除会作用到本机', () {
    final local = newFavoriteDb('local.db');
    addFavorite(local, 'x', time: '2026-12-01 12:00:00');
    local.dispose();

    final backup = newFavoriteDb('backup.db');
    addTombstone(backup, 'x', deletedTime: '2026-12-01 14:00:00');
    backup.dispose();

    SyncMerge.mergeFavoriteDb(
      localPath: '${tmp.path}/local.db',
      backupPath: '${tmp.path}/backup.db',
    );

    expect(favoritesOf('${tmp.path}/local.db'), isEmpty,
        reason: '另一台设备删了，本机这份也要跟着删');
  });

  test('文件夹：备份里新增的收藏夹要建出来并补条目', () {
    final local = newFavoriteDb('local.db');
    addFavorite(local, 'a', time: '2026-12-01 10:00:00');
    local.dispose();

    final backup = newFavoriteDb('backup.db', folders: ['default', '科幻']);
    addFavorite(backup, 'b', time: '2026-12-01 11:00:00');
    addFavorite(backup, 'c', folder: '科幻', time: '2026-12-01 11:30:00');
    backup.dispose();

    SyncMerge.mergeFavoriteDb(
      localPath: '${tmp.path}/local.db',
      backupPath: '${tmp.path}/backup.db',
    );

    expect(favoritesOf('${tmp.path}/local.db'), ['a', 'b']);
    expect(favoritesOf('${tmp.path}/local.db', folder: '科幻'), ['c']);
  });

  test('墓碑时间跨格式：epoch 毫秒比旧的日期字符串新时不能被覆盖', () {
    // 本机（新版）写 epoch 毫秒：2026-12-05 14:00
    final newer = DateTime(2026, 12, 5, 14).millisecondsSinceEpoch.toString();
    // 备份（旧版）写日期字符串：2026-12-05 10:00
    const older = '2026-12-05 10:00:00';

    final local = newFavoriteDb('local.db');
    addTombstone(local, 'x', deletedTime: newer);
    local.dispose();

    final backup = newFavoriteDb('backup.db');
    addTombstone(backup, 'x', deletedTime: older);
    addFavorite(backup, 'x', time: '2026-12-05 12:00:00');
    backup.dispose();

    SyncMerge.mergeFavoriteDb(
      localPath: '${tmp.path}/local.db',
      backupPath: '${tmp.path}/backup.db',
    );

    // 字典序下 "2026-..." > "1764..."，旧实现会把墓碑改成 10:00，
    // 于是 12:00 收藏的条目被判定为"比墓碑新"而复活。
    expect(tombstoneTimeOf('${tmp.path}/local.db', 'x'), newer,
        reason: 'epoch 毫秒的 14:00 才是更新的删除时间');
    expect(favoritesOf('${tmp.path}/local.db'), isEmpty,
        reason: '14:00 删的条目不能被 12:00 的备份收藏复活');
  });

  test('本机没有收藏库时整体采用备份', () {
    final backup = newFavoriteDb('backup.db');
    addFavorite(backup, 'a', time: '2026-12-01 10:00:00');
    backup.dispose();

    final changed = SyncMerge.mergeFavoriteDb(
      localPath: '${tmp.path}/local.db',
      backupPath: '${tmp.path}/backup.db',
    );

    expect(changed, -1, reason: '-1 表示"整体采用备份"');
    expect(File('${tmp.path}/local.db').existsSync(), isTrue);
    expect(favoritesOf('${tmp.path}/local.db'), ['a']);
  });

  test('备份不存在时什么都不做', () {
    final local = newFavoriteDb('local.db');
    addFavorite(local, 'a', time: '2026-12-01 10:00:00');
    local.dispose();

    final changed = SyncMerge.mergeFavoriteDb(
      localPath: '${tmp.path}/local.db',
      backupPath: '${tmp.path}/nope.db',
    );

    expect(changed, 0);
    expect(favoritesOf('${tmp.path}/local.db'), ['a']);
  });

  // ---------------------------------------------------------------- cookies

  Database newCookieDb(String fileName) {
    final db = sqlite3.open('${tmp.path}/$fileName');
    db.execute('''
      create table if not exists cookies (
        name TEXT NOT NULL,
        value TEXT NOT NULL,
        domain TEXT NOT NULL,
        path TEXT,
        expires INTEGER,
        secure INTEGER,
        httpOnly INTEGER,
        primary key (name, domain, path)
      );
    ''');
    db.execute('''
      create table if not exists deleted_cookies (
        name TEXT NOT NULL,
        domain TEXT NOT NULL,
        path TEXT,
        primary key (name, domain, path)
      );
    ''');
    return db;
  }

  void addCookie(Database db, String name, String value,
      {String domain = 'example.com', String path = '/', int? expires}) {
    db.execute(
      'insert or replace into cookies (name, value, domain, path, expires, secure, httpOnly) '
      'values (?, ?, ?, ?, ?, ?, ?);',
      [name, value, domain, path, expires, 1, 1],
    );
  }

  Map<String, String> cookiesOf(String path) {
    final db = sqlite3.open(path);
    try {
      return {
        for (final row in db.select('select name, value from cookies;'))
          row['name'] as String: row['value'] as String,
      };
    } finally {
      db.dispose();
    }
  }

  test('cookie：按主键并集，过期时间更晚的胜出', () {
    final local = newCookieDb('cookies.db');
    addCookie(local, 'sid', 'old', expires: 1000);
    local.dispose();

    final backup = newCookieDb('backup_cookies.db');
    addCookie(backup, 'sid', 'new', expires: 2000);
    addCookie(backup, 'tok', 'v', expires: 2000);
    backup.dispose();

    final changed = SyncMerge.mergeCookiesDb(
      localPath: '${tmp.path}/cookies.db',
      backupPath: '${tmp.path}/backup_cookies.db',
    );

    expect(cookiesOf('${tmp.path}/cookies.db'), {'sid': 'new', 'tok': 'v'});
    expect(changed, 2, reason: 'sid 更新 + tok 新增');
  });

  test('cookie：本机退出登录过的不会被补回来', () {
    final local = newCookieDb('cookies.db');
    addCookie(local, 'keep', 'k', expires: 1000);
    local.execute(
      "insert or replace into deleted_cookies (name, domain, path) "
      "values ('gone', 'example.com', '/');",
    );
    local.dispose();

    final backup = newCookieDb('backup_cookies.db');
    addCookie(backup, 'gone', 'should-not-come-back', expires: 3000);
    backup.dispose();

    SyncMerge.mergeCookiesDb(
      localPath: '${tmp.path}/cookies.db',
      backupPath: '${tmp.path}/backup_cookies.db',
    );

    expect(cookiesOf('${tmp.path}/cookies.db').containsKey('gone'), isFalse,
        reason: '退出登录之后再同步，不能自己又登回去');
    expect(cookiesOf('${tmp.path}/cookies.db')['keep'], 'k');
  });
}
