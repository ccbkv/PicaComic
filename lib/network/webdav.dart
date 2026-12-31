import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart' show DioException;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/network/download.dart';
import 'package:pica_comic/utils/extensions.dart';
import 'package:pica_comic/utils/io_tools.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:webdav_client/webdav_client.dart';

import '../base.dart';

/// 创建一个 WebDAV 客户端，并**一开始就使用 Basic 认证**。
///
/// 背景（这是本项目 WebDAV 同步屡屡失败的根本原因）：
/// `webdav_client` 的 `newClient()` 会把认证状态初始化为 `AuthType.NoAuth`，
/// 其 `authorize()` 返回 null，因此**第一个请求不带 `authorization` 头**。
/// 服务器只能回 401，客户端收到 401 后才切换成 `BasicAuth` 重试。
///
/// 对大多数 WebDAV 服务这只是多一个来回；但 OpenList / AList 这类服务会按
/// 客户端 IP 统计"认证失败"次数，超过阈值（默认 5 次）就返回 429 并把该 IP
/// 锁定一段时间（默认 5 分钟）。而 `OPTIONS` 以外的每个请求都会先白送一次
/// 401，于是**每同步一次就必然消耗一次失败额度**，同步几次就被锁，表现为
/// "浏览器能打开 WebDAV，App 却报 Too Many Requests"。
///
/// 解法：直接预置 `BasicAuth`，让第一个请求就带认证头，从源头不再产生 401。
/// 唯一风险是服务器只支持 Digest——那种情况下 401 后不会自动降级（库的
/// 自动切换只对 NoAuth 生效）。实践中面向 OpenList/AList/Nextcloud 等，
/// Basic 认证是普遍支持的，因此这里以 Basic 为主。
Client _newAuthedClient(String url, String user, String password) {
  return Client(
    uri: url.endsWith('/') ? url : '$url/',
    c: WdDio(debug: false),
    auth: BasicAuth(user: user, pwd: password),
    debug: false,
  );
}

/// 带指数退避的重试。
///
/// 关键约束：遇到服务器限流（429 Too Many Requests）必须立刻放弃。
/// 原因是限制通常按客户端 IP 计数并会锁定一段时间（OpenList 默认锁 5 分钟），
/// 越重试锁得越久，用户体验只会更差——这一点在真实环境里已被反复验证。
Future<bool> _retryZone(Future<bool> Function() fn) async {
  int time = 1;
  while (time < 1 << 3) {
    var res = await fn();
    if (res) {
      return true;
    }
    if (lastSyncErrorWasRateLimit) {
      // 已经被限流，继续重试只会延长锁定期。
      return false;
    }
    await Future.delayed(Duration(seconds: time));
    time *= 2;
  }
  return false;
}

/// 最近一次同步是否因服务器限流（429）而失败。
/// 由 [Webdav] 在失败时设置，供 [_retryZone] 判断是否值得继续重试。
bool lastSyncErrorWasRateLimit = false;

/// 服务器上保留的**日期**数量（不是份数，也不是「最近几天」）。
///
/// 规则：同一天的所有备份只留最新那一份，不同日期各留一份，最多留 [保留日期数] 个日期。
///
/// 关键区别 —— 数的是「有备份的日期」，不是日历上往前推几天：
///   天天用：保留最近 3 天，共 3 份。
///   一周开一次：保留最近 3 次打开产生的 3 个日期（跨度可能是三周），仍然是 3 份。
/// 所以哪怕隔了很久才打开一次 App，也绝不会出现「只剩一份」的情况 —— 只要历史上
/// 传过 3 个不同日期，就一定还有 3 份。
///
/// 为什么不是「只留最近 N 份」：收藏一变就上传一次，十几次操作就能把几天前的
/// 备份全部挤掉。按日期分组后，同一天的中间产物被折叠，跨天的保留，总量恒定在 3 份。
const int _keepDays = 3;

/// 从远端路径里取出版本号，用于排序；取不到时按 0 处理。
int _backupVersion(String path) {
  var name = path.split('/').last;
  var match = RegExp(r'^(\d+)').firstMatch(name);
  return int.tryParse(match?.group(1) ?? '') ?? 0;
}

/// 备份属于哪一天，返回 `yyyyMMdd` 形式的整数；认不出来时返回 -1。
///
/// 版本号是上传时的**秒级**时间戳（见 [Webdav._uploadInternal] 里的
/// `millisecondsSinceEpoch ~/ 1000`），所以能还原出日期。
///
/// 必须转成本地时间再取日期：master 老代码直接 `version ~/ 86400` 得到的是
/// **UTC 日**，东八区要到早上 08:00 才跨天 —— 于是「今早传的」和「今下午传的」
/// 被判成两个不同的日子，同一天里堆一堆文件，而真正的跨天旧文件反而删不掉。
int _backupDay(String path) {
  final seconds = _backupVersion(path);
  if (seconds <= 0) return -1;
  final t = DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toLocal();
  return t.year * 10000 + t.month * 100 + t.day;
}

/// 从服务器上已有的备份里挑出**应该删除**的那些。
///
/// 规则：按日期分组，同一天只留版本号最大的那份；连同本次新写入的
/// [newVersion] 所占的那一天，总共最多保留 [keepDays] 个不同的日期。
///
/// 数的是「有备份的日期」，不是日历上往前推几天：
///   天天用   → 保留最近 3 天，共 3 份。
///   一周开一次 → 保留最近 3 次上传产生的 3 个日期，仍然只有 3 份。
/// 所以隔很久才打开一次 App，也绝不会出现「只剩一份」的情况。
///
/// 认不出日期的文件一律不删 —— 宁可留着，也不动来路不明的备份。
@visibleForTesting
List<String> backupsToDelete({
  required Iterable<String> paths,
  required String newVersion,
  int keepDays = _keepDays,
}) {
  final sorted = paths.toList()
    ..sort((a, b) => _backupVersion(b).compareTo(_backupVersion(a)));
  final newDay = _backupDay("$newVersion.picadata");
  final keptDays = <int>[if (newDay >= 0) newDay];
  final toDelete = <String>[];
  for (final path in sorted) {
    final day = _backupDay(path);
    if (day < 0) continue;
    if (keptDays.contains(day)) {
      toDelete.add(path); // 这一天已经有更新的那份了
    } else if (keptDays.length < keepDays) {
      keptDays.add(day); // 新的一天，占一个名额
    } else {
      toDelete.add(path); // 超出保留的日期数
    }
  }
  return toDelete;
}

class Webdav {
  static bool _isOperating = false;

  /// Human-readable reason for the most recent sync failure, shown to the user.
  static String? lastError;

  /// 上传期间又被要求上传一次（比如连续点了几个收藏）。
  ///
  /// 旧实现直接把后来的请求丢掉，结果是「最后一次改动没传上去，要等下一次
  /// 触发」。这里改成记一个待办：当前这轮结束后再补跑一次，既不排队等待
  /// （避免自等死锁），也不会漏掉最后一次状态。
  static bool _pendingUpload = false;

  /// 是否正处于「上传前的预合并」里。
  ///
  /// 预合并会走 importData → 重载收藏 → 一串 addComic → saveData() → 回到
  /// uploadData。这些是合并过程的副作用，不是用户新加的收藏，不该触发补传，
  /// 否则每次预合并都会多传一轮。
  static bool _inPreMerge = false;

  /// 自动上传的防抖窗口。
  ///
  /// 原来收藏一变就直接上传：点一次收藏 = 打包几 MB 的 zip + 一次完整 PUT，
  /// 连续点十几本就是十几次往返，还会把服务器上的备份刷成一堆同一天的副本。
  ///
  /// 攒 20 秒再发：这期间再有改动就重置窗口，静默 20 秒后一次性传完。
  /// 手动同步、切后台、退出前都会走 [flushPendingUpload] 立刻发，不等窗口。
  ///
  /// 已知缺口：进程被系统直接杀掉时窗口里的改动不会发出去。但本机数据是
  /// 完整的，下次任何操作都会重新触发，不会丢数据 —— 只是「晚一点同步」。
  static Timer? _debounce;
  static const Duration _debounceDelay = Duration(seconds: 20);

  static void _scheduleUpload() {
    // 没配置就别起定时器 —— 否则每次改设置都会在 20 秒后空跑一次解析。
    // settings[45] 是 dynamic，先做类型检查再交给 _parseConfig。
    final config = appdata.settings[45];
    if (config is! String || _parseConfig(config) == null) return;
    _debounce?.cancel();
    _debounce = Timer(_debounceDelay, () {
      _debounce = null;
      uploadData(null, true);
    });
  }

  /// 把攒着的改动立刻传上去（切后台 / 退出 / 手动同步前调用）。
  ///
  /// 没有待发改动时直接返回 true，不产生任何网络请求。
  static Future<bool> flushPendingUpload() {
    if (_debounce?.isActive != true) {
      return Future.value(true);
    }
    _debounce!.cancel();
    _debounce = null;
    return uploadData(null, true);
  }

  /// Sync current data to webdav server. Return true if success.
  ///
  /// [immediate] 为 false（默认）且没有显式传 [config] 时，只登记一次
  /// 「有待上传的改动」，由防抖窗口决定何时真正发出。传了 [config]
  /// 一定是设置页的手动操作，无条件立即执行。
  static Future<bool> uploadData([String? config, bool immediate = false]) async {
    if (!immediate && config == null) {
      _scheduleUpload();
      return true;
    }
    // 已经有一次上传在跑：记下「还有新的改动」，不排队等待。
    //
    // 旧实现在这种情况会 `while (_isOperating) await ...` 自等 —— 因为
    // _uploadInternal 内部的「上传前预合并」会走 importData → 恢复收藏/
    // 历史 → 触发 saveData() → 回到这里，形成死锁。
    // 同步本身是「最后一次为准」的幂等操作，重入时不等待，但要在本轮结束后补一次。
    if (_isOperating) {
      if (!_inPreMerge) {
        _pendingUpload = true;
      }
      return true;
    }
    _isOperating = true;
    try {
      var result = await _uploadInternal(config);
      // 本轮跑完时若又攒了新的改动，补传一次（只补一轮，避免无休止地转）。
      if (_pendingUpload) {
        _pendingUpload = false;
        try {
          result = await _uploadInternal(config) && result;
        } catch (e, s) {
          LogManager.addLog(LogLevel.error, "Sync",
              "Follow-up upload after concurrent change failed.\n$e\n$s");
        }
      }
      return result;
    } finally {
      _isOperating = false;
      _pendingUpload = false;
    }
  }

  /// 执行上传（不处理并发锁），供 [uploadData] 和下载后的自动回传复用。
  ///
  /// [mergeBeforeUpload] 为 true 时，会先把服务器上的现有备份拉下来与本机
  /// 做并集合并，再写回服务器。这样「A 机上传 → B 机上传」不会把 A 的数据
  /// 整盘覆盖掉，用户也不需要再讲究「谁先上传谁后下载」的顺序。
  static Future<bool> _uploadInternal(String? config,
      {bool mergeBeforeUpload = true}) async {
    lastError = null;
    // 每次开始都清掉上一次的限流标记，否则上一个请求的 429 会让这一次的
    // 其它失败被误判成限流，从而放弃正常重试。
    lastSyncErrorWasRateLimit = false;
    config ??= appdata.settings[45];
    var configs = _parseConfig(config);
    if (configs == null) {
      // Not configured / disabled: this is not an error.
      return true;
    }
    LogManager.addLog(LogLevel.info, "network", "Uploading Data");
    var client = _newAuthedClient(configs[0], configs[1], configs[2]);
    // 部分服务器（nginx 系、部分 WebDAV 网关）对 text/plain 的 PUT 直接拒绝，
    // 二进制类型最通用。
    client.setHeaders({'content-type': 'application/octet-stream'});
    // 只设连接超时是不够的：连接建立之后，服务器或中间代理可能再也不回包，
    // 请求会无限期挂着，`_isOperating` 永远不释放 —— 后续每次同步都被重入
    // 保护挡掉，表现就是「同步卡住不动，重启 App 才恢复」。
    // 发送/接收各给 60 秒：备份通常几 MB，正常网络远用不到。
    client.setConnectTimeout(15000);
    client.setSendTimeout(60000);
    client.setReceiveTimeout(60000);
    try {
      // 储存路径不存在时自动创建；失败不阻断上传（目录可能本来就存在）。
      try {
        await client.mkdirAll(configs[3]);
      } catch (e) {
        LogManager.addLog(
            LogLevel.warning, "Sync", "Failed to create webdav directory: $e");
      }
      // ── 第一步：先把服务器上的备份拉下来，与本机做并集合并 ──
      //
      // 为什么必须这么做：原来的上传是「把本机全量写上去」，服务器上原有的
      // 内容直接被覆盖。于是 A 机上传完、B 机再上传，A 的东西就没了 ——
      // 用户实测到的「两个都先上传的话，后面的会覆盖新的」正是这个原因。
      //
      // 只有「下载」那条路径会做合并（SyncMerge），上传不做，所以用户被迫
      // 遵守「先上传、再下载」的顺序。这里让上传也先合并一次，两边就对称了。
      // 预合并只在「服务器上的版本与本机上次合并/上传过的版本不同」时才做。
      //
      // 必须门控：收藏一变就走 saveData() → uploadData()，若不门控，每次点
      // 收藏都会下载整份备份、解压、合并收藏库、重启 DownloadManager 与
      // CookieJar、重载全部书源 —— 代价极高，还会打断正在进行的下载。
      // 上传成功后 settings[46] 就是服务器最新版本号，因此只有「别的设备推了
      // 新版本」才会真正触发一次预合并。
      var mergeOk = true;
      // 预合并「因为出错而没做成」，与「故意跳过」要分开对待：
      //   - 跳过（有下载任务在跑）：本机数据是可信的，照旧上传
      //   - 出错：本机数据是否完整**未知**，绝不能拿它去盖服务器
      var mergeFailed = false;
      // 有下载任务在跑时跳过预合并。
      //
      // importData 内部会 `DownloadManager().dispose()` 再 `init()`，
      // 正在下载的章节会被直接打断。上传本身是幂等的，少一次预合并
      // 只是这次不合并别设备的新数据，代价远小于打断用户的下载。
      if (mergeBeforeUpload && DownloadManager().isDownloading) {
        mergeOk = false;
        LogManager.addLog(LogLevel.info, "Sync",
            "Download in progress, skip pre-upload merge.");
      }
      if (mergeBeforeUpload && mergeOk) {
        try {
          var existing = await client.readDir(configs[3]);
          int? maxVersion;
          for (var file in existing) {
            var name = file.name;
            if (name == null) continue;
            var version = name.split(".").first;
            if (version.isNum) {
              maxVersion = max(maxVersion ?? 0, int.parse(version));
            }
          }
          if (maxVersion != null &&
              maxVersion.toString() != appdata.settings[46]) {
            var cachePath = (await getApplicationCacheDirectory()).path;
            await client.read2File(
                "${configs[3]}$maxVersion.picadata", "$cachePath/picadata");
            // force=true  → 跳过版本号检查，一定执行合并
            // mergeSettings=false → **只合并收藏/历史等数据，完全不碰 settings**
            //
            // 后者是关键：此刻本机 settings 才是权威值（用户可能刚改完底栏、
            // 翻页方式，正要点上传）。若允许备份里的设置覆盖本机，用户会遇到
            // 「一上传，刚改的设置就变回服务器的旧值」——正是之前的核心困扰。
            bool merged;
            // 标记「正在预合并」：这段时间里由重载收藏触发的 uploadData
            // 都是合并的副作用，不该记成「还有新改动要补传」。
            _inPreMerge = true;
            try {
              merged = await importData("$cachePath/picadata", true, false);
            } finally {
              _inPreMerge = false;
            }
            if (!merged) {
              mergeOk = false;
              mergeFailed = true;
              LogManager.addLog(LogLevel.error, "Sync",
                  "Pre-upload merge failed, fallback to plain upload.");
            }
          }
        } catch (e) {
          // 服务器上没有备份、或拉取失败 —— 都不是致命错误，继续按普通上传走。
          // 但要记下「合并没做成」，后面就不会删旧备份。
          //
          // 这里同样标记 mergeFailed：拉取失败意味着「本机可能不是服务器的
          // 超集」（别设备可能刚推了新数据），此时把本机写上去就会盖掉它。
          mergeOk = false;
          mergeFailed = true;
          LogManager.addLog(
              LogLevel.info, "Sync", "Pre-upload merge skipped: $e");
        }
      }
      // 预合并完成后才刷新版本号，作为本次备份的文件名。
      // 顺序不能提前：上面的 importData 会写 settings[46]，
      // 若先取时间戳就会被它覆盖掉。
      final previousVersion = appdata.settings[46];
      appdata.settings[46] =
          (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      appdata.updateSettings(false);
      var files = await client.readDir(configs[3]);
      // 备份文件名是 "<unix秒>.picadata"。清理策略：按日期分组，同一天只留
      // 最新一份，最多保留 [_keepDays] 个不同的日期。
      //
      // 旧实现用 `int.parse(version) ~/ 86400 == now ~/ 86400` 判断"同一天"，
      // 看似合理，实则有个致命 bug：86400 秒切分的是 **UTC 日**，而中国是
      // UTC+8，本地时间每天 08:00 才跨 UTC 日界。于是"今天 07:33 上传的备份"
      // 和"今天 13:07 上传的备份"落在不同的 UTC 日，比较失败 → 旧文件不删，
      // 服务器上就攒下一堆 .picadata。
      //
      // 另一个坑：下载合并后会把结果"回推"服务器（见 downloadData 末尾），
      // 回推会生成一个新时间戳文件，此时服务器上恰好有 **1 个**旧文件。
      // 早期版本写的是 `stale.length > 1 ? stale.sublist(0, stale.length - 1) : []`
      // —— stale 只有 1 个时直接不删，于是"回推"永远留下一对文件。
      // 正确做法：本次要写的版本之外，按日期分组保留（见 [_keepDays]），
      // 同一天的旧文件和超出日期数的才删。
      var newVersion = appdata.settings[46];
      // 收集所有"不是本次要写入版本"的旧备份，稍后新文件写成功再统一清理。
      var stale = <String>[];
      for (var file in files) {
        var name = file.name;
        if (name == null || file.path == null) continue;
        var version = name.split(".").first;
        if (!version.isNum) continue;
        if (version == newVersion) continue;
        stale.add(file.path!);
      }
      // 安全闸门：预合并**出错**、而服务器上已经存在备份 —— 这次绝对不写。
      //
      // 典型场景就是用户报的那个「一同步收藏全没了」：
      // 刚装的 App 收藏库是空的，预合并一旦失败（拉不到备份 / 合并抛异常），
      // 旧逻辑仍然照常上传，于是用一份空库覆盖了服务器；而且新文件名的时间戳
      // 更新，别的设备下次同步会优先取它 —— 表现就是「所有收藏都没了」。
      //
      // 这里宁可这次不上传、让 UI 报错，也不能拿一份**来路不明**的数据去
      // 覆盖服务器上唯一可信的备份。首次上传（服务器上还没有任何备份）不受
      // 影响，那是正常路径。
      if (mergeFailed && files.isNotEmpty) {
        // 版本号刚才已经被推进成「本次准备写入的名字」，但这次不写了，
        // 必须还原 —— 否则下次自动同步会以为本机已经是最新版而不再下载。
        appdata.settings[46] = previousVersion;
        appdata.updateSettings(false);
        lastError = "同步前的合并没有成功，为保护服务器上的备份，本次已取消上传";
        LogManager.addLog(LogLevel.error, "Sync",
            "Abort upload: pre-upload merge failed while the server already "
            "has ${files.length} backup(s). Refusing to overwrite them.");
        return false;
      }
      if (!mergeOk) {
        // 预合并没有成功：本机不一定是服务器那份的超集，此时删旧备份等于
        // 把唯一的回滚点也毁掉（最坏情况是用落后数据覆盖掉服务器最新备份）。
        // 一份都不删，等下次成功合并时再清理。
        LogManager.addLog(LogLevel.warning, "Sync",
            "Pre-upload merge unavailable, keeping ${stale.length} old backup(s).");
        stale.clear();
      } else {
        // 保留策略：按日期分组，同一天只留最新一份，最多留 [_keepDays] 个日期。
        // 具体判断在 [backupsToDelete] 里，这里只负责调用。
        stale = backupsToDelete(
          paths: stale,
          newVersion: appdata.settings[46],
        );
      }
      // 先写入新版本，成功之后再清理旧文件。
      // 顺序很重要：若先删旧再写新，一旦写入失败（网络中断/配额满）就会
      // 连旧备份也丢掉，服务器上什么都不剩。先写后删则最坏情况只是留下
      // 一对文件（下次上传会再清一次），不会造成数据丢失。
      await client.writeFromFile(await exportDataToFile(false, "${App.cachePath}/userdata.picadata"),
          "${configs[3]}${appdata.settings[46]}.picadata");
      // 新备份落盘成功，现在才安全执行清理（只删 stale 里剩下的旧版本）。
      for (var path in stale) {
        try {
          await client.remove(path);
          LogManager.addLog(LogLevel.info, "Sync", "Removed stale backup: $path");
        } catch (e) {
          // 单个旧文件删不掉不影响本次上传。
          LogManager.addLog(LogLevel.error, "Sync",
              "Failed to remove stale backup $path\n$e");
        }
      }
    } catch (e, s) {
      lastSyncErrorWasRateLimit = _isTooManyRequests(e);
      lastError = _describeError(e, stage: "上传");
      LogManager.addLog(LogLevel.error, "Sync",
          "Failed to upload data to webdav server.\n$e\n$s");
      return false;
    }
    lastSyncErrorWasRateLimit = false;
    return true;
  }

  /// OpenList 等服务器会对同一 IP 的连续认证失败做限流：超过阈值后
  /// 返回 429 并锁定 5 分钟。而 webdav_client 首次请求不带认证头
  /// （先匿名试探拿 401，再切 BasicAuth 重试），每次调用都会白送一次
  /// 失败计数。这里识别出 429，避免上层继续重试把锁定期拖长。
  ///
  /// 判定必须读响应状态码：webdav_client 的 newResponseError() 用的是
  /// `DioException` 的通用构造函数（message 为 null、error 是 statusMessage），
  /// `toString()` 只有 "[bad response]: null"，**不含状态码** —— 只靠字符串
  /// 匹配会漏判，还会把 URL 里恰好带 "429" 的请求误判成限流。
  static bool _isTooManyRequests(Object e) {
    if (e is DioException) {
      var code = e.response?.statusCode;
      if (code == 429) {
        return true;
      }
      if (code != null) {
        // 明确的其它状态码：只有当服务器自己说 "too many requests" 时才算。
        var text = "${e.message} ${e.error}".toLowerCase();
        return text.contains('too many requests');
      }
    }
    return e.toString().toLowerCase().contains('too many requests');
  }

  /// 配置串是否完整可用（`url;user;password;path`）。
  ///
  /// 设置页在调上传/下载前先用它挡一道：配置不完整时 [_parseConfig] 返回
  /// null，同步层按「未配置」直接返回 true，UI 就会误报「上传成功」。
  static bool isConfigured(String? config) {
    if (config == null) return false;
    var configs = _parseConfig(config);
    if (configs == null) return false;
    // url 是必须的；用户名/密码允许为空（有些 WebDAV 开了匿名访问），
    // 但地址为空一定不可用。
    return configs[0].isNotEmpty;
  }

  /// Parse the webdav config string `url;user;password;path`.
  ///
  /// Returns null when sync is not configured / disabled. Also tolerates the
  /// legacy "disabled" form that had a trailing ";0" appended.
  static List<String>? _parseConfig(String config) {
    var configs = config.split(';');
    if (configs.length < 4) return null;
    if (configs.elementAtOrNull(0) == "") return null;
    // Take the first 4 segments, ignoring any trailing marker.
    var result = configs.sublist(0, 4);
    // Normalize: trim whitespace and ensure the path ends with a separator.
    result[0] = result[0].trim();
    result[3] = result[3].trim();
    if (result[3].isEmpty) {
      result[3] = "/";
    }
    if (!result[3].endsWith('/') && !result[3].endsWith('\\')) {
      result[3] += '/';
    }
    return result;
  }

  /// Turn a low-level exception into something a user can act on.
  static String _describeError(Object e, {required String stage}) {
    var s = e.toString();
    if (_isTooManyRequests(e)) {
      return "$stage失败：服务器暂时拒绝了本机（429 请求过多）。"
          "常见原因是密码错误或连续重试触发了服务器的 IP 限流，通常需要等待约 5 分钟再试。"
          "请先确认用户名/密码正确，然后等待几分钟后重试。";
    }
    if (s.contains('Timeout') || s.contains('timeout')) {
      return "$stage超时：无法连接到 WebDAV 服务器，请确认地址可访问（外网需组网或端口映射）";
    }
    if (s.contains('404')) {
      return "$stage失败：服务器返回 404，储存路径不存在或拼写错误";
    }
    if (s.contains('401') || s.contains('403')) {
      return "$stage失败：认证被拒绝，请检查用户名/密码";
    }
    if (s.contains('SocketException') || s.contains('Connection')) {
      return "$stage失败：无法建立连接，请检查网络与地址";
    }
    return "$stage失败：$s";
  }

  /// 从服务器下载备份并合并进本机。
  ///
  /// [force] 为 true 时跳过「服务器版本号与本机相同就跳过」的判断，
  /// 一定要执行一次导入。手动点「下载」必须传 true。
  ///
  /// [pullSettings] 决定**这次下载要不要把服务器上的设置也拉过来覆盖本机**：
  ///
  /// - `true` —— 手动「下载数据」按钮。语义就是「以服务器为准」，
  ///   用户在设置页先把某项改成不一样的，再点下载，期望它变回备份里的值。
  /// - `false`（默认）—— **自动同步**（启动时、切回前台每 2 小时一次）。
  ///   这类同步只应该合并收藏/历史等**数据**，绝不能碰 `settings`。
  ///
  /// 为什么自动同步必须传 false：自动同步是无感的、用户根本没点过任何按钮。
  /// 若它顺手把服务器设置覆盖到本机，就会出现「我在这台机器上改好了翻页模式 /
  /// 底栏，什么都没点，只是重开了一下 App，设置就被打回服务器上的旧值」。
  /// 这正是多设备场景下最容易踩的坑 —— 用户在 A 机改了设置但没上传，
  /// B 机一启动就把 A 机的改动冲掉了。
  static Future<bool> downloadData([String? config, bool force = false,
      bool pullSettings = false]) async {
    // 与 uploadData 对称的重入保护。
    //
    // 不加这个守卫的话，第二次调用会直接把 _isOperating 置 true，而先返回的
    // 那次在 finally 里把它置 false —— 锁被提前释放，两次同步的 importData
    // 就可能交错执行（一边解压一边改库），后果不可预测。
    if (_isOperating) {
      return true;
    }
    _isOperating = true;
    // 传了 config 一定意味着是手动（设置页的测试/下载按钮带的配置字符串），
    // 此时无条件强制覆盖；否则由调用方通过 force 显式声明。
    force = force || config != null;
    // 显式传了 config（设置页按钮）同样视为「以服务器为准」。
    if (config != null) {
      pullSettings = true;
    }
    lastError = null;
    // 同上：进来先清限流标记，避免上一次 429 影响本次的重试判断。
    lastSyncErrorWasRateLimit = false;
    try {
      config ??= appdata.settings[45];
      var configs = _parseConfig(config);
      if (configs == null) {
        return true;
      }
      LogManager.addLog(LogLevel.info, "network", "Downloading Data");
      var client = _newAuthedClient(configs[0], configs[1], configs[2]);
      // 只设连接超时是不够的：连接建立之后，服务器或中间代理可能再也不回包，
    // 请求会无限期挂着，`_isOperating` 永远不释放 —— 后续每次同步都被重入
    // 保护挡掉，表现就是「同步卡住不动，重启 App 才恢复」。
    // 发送/接收各给 60 秒：备份通常几 MB，正常网络远用不到。
    client.setConnectTimeout(15000);
    client.setSendTimeout(60000);
    client.setReceiveTimeout(60000);
      try {
        var files = await client.readDir(configs[3]);
        int? maxVersion;
        for (var file in files) {
          var name = file.name;
          if (name != null) {
            var version = name.split(".").first;
            if (version.isNum) {
              maxVersion = max(maxVersion ?? 0, int.parse(version));
            }
          }
        }

        if (maxVersion == null) {
          lastError = "服务器上没有找到任何备份文件，请先在上传端执行一次上传";
          LogManager.addLog(LogLevel.error, "Sync",
              "No backup file found on webdav server.");
          return false;
        }

        // Only skip when this is an automatic (non-forced) sync AND we already
        // have exactly this version. A manual download always proceeds.
        if (!force && maxVersion.toString() == appdata.settings[46]) {
          LogManager.addLog(LogLevel.info, "Sync",
              "No updated version of data.\nStop downloading data.");
          return true;
        }

        final fileName = "$maxVersion.picadata";

        var cachePath = (await getApplicationCacheDirectory()).path;
        await client.read2File(
            "${configs[3]}$fileName", "$cachePath/picadata");
        // Force import: a manual download must never be silently skipped by the
        // internal settings[46] version comparison.
        //
        // pullSettings 决定这次下载要不要把服务器上的设置也拉过来覆盖本机：
        //   手动下载 → true，把服务器设置一并拉过来（"以服务器为准"）
        //   自动同步 → false，只合并收藏/历史，本机设置原样保留
        var res = await importData("$cachePath/picadata", true, pullSettings);
        if (!res) {
          lastError = lastImportError ?? "导入备份数据失败";
          return false;
        }
        // 合并成功后必须把本机版本号推进到这次导入的版本。
        //
        // 为什么不能省：settings[46] 已被列入「本机身份设置」，导入时恒定保留
        // 本机值，因此它**不会**被备份里的版本号覆盖。若不在这里手动推进，
        // 上面的 `maxVersion == settings[46]` 永远不成立 —— 表现为每次启动、
        // 每 2 小时自动同步都重新下载并导入一遍（还会 dispose DownloadManager
        // 和 CookieJar，打断正在进行的下载）。
        appdata.settings[46] = maxVersion.toString();
        appdata.updateSettings(false);
        // 若本次下载把备份里"本机没有"的收藏合并了进来，说明本机现在是
        // 超集。此时必须把合并结果回传服务器，否则其它设备下次同步时，
        // 会因为服务器上仍是旧备份而再次"看不到"这些收藏。
        if (lastImportMergedSomething) {
          LogManager.addLog(LogLevel.info, "Sync",
              "Merged new data from server, pushing merged result back.");
          try {
            // 注意：downloadData 当前已持有 _isOperating，必须用内部方法，
            // 否则 uploadData 会在锁上等待自己而死锁。
            //
            // mergeBeforeUpload: false —— 本次刚刚才把服务器备份合并进本机，
            // 本机此刻就是超集，再拉一次没有意义，只会白白多一轮请求。
            await _uploadInternal(config, mergeBeforeUpload: false);
          } catch (e, s) {
            // 回传失败不影响本次下载结果，仅记录日志。
            LogManager.addLog(LogLevel.error, "Sync",
                "Failed to push merged data back.\n$e\n$s");
          }
        }
        // 本次下载成功：清掉可能由「回推」失败留下的限流标记。
        lastSyncErrorWasRateLimit = false;
        return true;
      } catch (e, s) {
        lastSyncErrorWasRateLimit = _isTooManyRequests(e);
        lastError = _describeError(e, stage: "下载");
        LogManager.addLog(LogLevel.error, "Sync",
            "Failed to download data from webdav server.\n$e\n$s");
        return false;
      }
    } finally {
      _isOperating = false;
      // 下载/合并过程中，重载收藏会触发一串 addComic → saveData() → uploadData()，
      // 那些请求被重入保护挡掉了，只留下一个待办标记。
      //
      // 这里**不能无条件清掉**：末尾那次回推只在 `lastImportMergedSomething`
      // 为真时才执行 —— 也就是「服务器上有本机缺的东西」。如果服务器备份只是
      // 本机的子集（最常见：本机刚加了收藏，服务器还是旧的），回推根本不会跑，
      // 此时清掉标记就等于把用户在下载期间新增的收藏丢了，要等到下次有别的
      // 操作触发上传才会同步出去。
      //
      // 补传走 microtask：本函数的返回值已经确定，不能在这里 await 拖住调用方；
      // 失败只记日志，下次改动会再触发。
      final pending = _pendingUpload;
      _pendingUpload = false;
      if (pending) {
        Future.microtask(() async {
          try {
            // immediate: 这里已经等过一次下载了，不能再进防抖窗口。
            await uploadData(null, true);
          } catch (e, s) {
            LogManager.addLog(LogLevel.error, "Sync",
                "Follow-up upload after download failed.\n$e\n$s");
          }
        });
      }
    }
  }

  static void syncData() async {
    var configs = _parseConfig(appdata.settings[45]);
    if (configs == null) {
      return;
    }
    var controller = showLoadingDialog(
      App.globalContext!,
      barrierDismissible: false,
      allowCancel: true,
      message: "同步数据中".tl,
      cancelButtonText: "隐藏".tl,
    );
    // 自动同步（启动时/定时）走非强制路径：服务器版本与本机一致就跳过，
    // 避免每次启动都重新导入一遍。用户手动点"下载"不走这里。
    var res = await _retryZone(() => Webdav.downloadData(null, false));
    await Future.delayed(const Duration(milliseconds: 50));
    controller.close();
    if (!res) {
      // Do NOT corrupt the stored config (old code appended ";" markers which
      // permanently broke sync). Just report and offer a retry.
      showToast(
        message: (lastError ?? "下载数据失败").tl,
        trailing: Button.icon(
          onPressed: () => syncData(),
          icon: const Icon(Icons.refresh),
        ),
      );
    }
  }
}
