import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/components/components.dart' show showToast;
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/foundation/image_manager.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/comic_comments_helper.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/foundation/ohos_download_bridge.dart';
import 'package:pica_comic/foundation/ohos_path_provider.dart';
import 'package:pica_comic/foundation/platform_utils.dart';
import 'package:pica_comic/foundation/sqlite_connection.dart';
import 'package:pica_comic/network/custom_download_model.dart';
import 'package:pica_comic/network/download_model.dart';
import 'package:pica_comic/network/eh_network/eh_download_model.dart';
import 'package:pica_comic/network/eh_network/eh_models.dart';
import 'package:pica_comic/network/eh_network/get_gallery_id.dart';
import 'package:pica_comic/network/favorite_download.dart';
import 'package:pica_comic/network/hitomi_network/hitomi_download_model.dart';
import 'package:pica_comic/network/hitomi_network/hitomi_models.dart';
import 'package:pica_comic/network/htmanga_network/ht_download_model.dart';
import 'package:pica_comic/network/htmanga_network/models.dart';
import 'package:pica_comic/network/jm_network/jm_download.dart';
import 'package:pica_comic/network/jm_network/jm_models.dart';
import 'package:pica_comic/network/nhentai_network/download.dart';
import 'package:pica_comic/network/picacg_network/picacg_download_model.dart';
import 'package:pica_comic/pages/download_page.dart';
import 'package:pica_comic/utils/extensions.dart';
import 'package:pica_comic/utils/io_extensions.dart';
import 'package:pica_comic/utils/io_tools.dart';
import 'package:pica_comic/utils/translations.dart';

import 'nhentai_network/models.dart';
import 'picacg_network/models.dart';

typedef DownloadingCallback = void Function();

class DownloadManager with _DownloadDb implements Listenable {
  static DownloadManager? cache;

  factory DownloadManager() => cache ?? (cache = DownloadManager._create());

  DownloadManager._create();

  ///下载目录
  @override
  String? path;

  ///下载队列
  var downloading = Queue<DownloadingItem>();

  ///是否正在下载
  bool isDownloading = false;

  ///是否出现了错误
  bool _error = false;

  ///是否出现了错误
  bool get error => _error;

  ///是否初始化
  bool _runInit = false;

  final List<VoidCallback> _listeners = [];

  @override
  void addListener(VoidCallback listener) {
    _listeners.add(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }

  void notifyListeners() {
    for (var listener in List<VoidCallback>.of(_listeners)) {
      listener();
    }
  }

  ///获取下载目录
  Future<void> _getPath() async {
    if (appdata.settings[22] == "") {
      if (PlatformUtils.isOhos) {
        final legacyAppPath = await getApplicationSupportDirectory();
        final legacyPath = "${legacyAppPath.path}/download";
        final newPath = await OhosDownloadBridge.ensureDownloadDir() ??
            OhosPathProvider.sharedDownloadRoot;
        if (legacyPath != newPath) {
          final legacyDir = Directory(legacyPath);
          final newDir = Directory(newPath);
          final newDirIsEmpty =
              !newDir.existsSync() || newDir.listSync().isEmpty;
          if (legacyDir.existsSync() && newDirIsEmpty) {
            try {
              if (!newDir.existsSync()) {
                newDir.createSync(recursive: true);
              }
              await copyDirectory(legacyDir, newDir);
              await legacyDir.delete(recursive: true);
            } catch (e, s) {
              LogManager.addLog(LogLevel.error, "IO",
                  "Failed to migrate OHOS downloads to public directory\n$e\n$s");
            }
          }
        }
        path = newPath;
      } else {
        final appPath = await getApplicationSupportDirectory();
        path = "${appPath.path}/download";
      }
    } else {
      path = appdata.settings[22];
    }
    if (App.isIOS) {
      if (path!.startsWith('/var/mobile/Containers/Data/Application/')) {
        if (!Directory(path!).existsSync()) {
          final appPath = await getApplicationSupportDirectory();
          path = "${appPath.path}/download";
        }
      }
    }
    var dir = Directory(path!);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (App.isAndroid) {
      var file = File("$path/.nomedia");
      if (!file.existsSync()) {
        await file.create();
      }
    }
  }

  ///更换下载目录
  Future<String> updatePath(String newPath, {bool transform = true}) async {
    if (transform) {
      var source = Directory(path!);
      final appPath = await getApplicationSupportDirectory();
      final defaultPath = PlatformUtils.isOhos
          ? (await OhosDownloadBridge.ensureDownloadDir() ??
              OhosPathProvider.sharedDownloadRoot)
          : "${appPath.path}${pathSep}download";
      var destination = Directory(newPath.isEmpty ? defaultPath : newPath);
      try {
        await copyDirectory(source, destination);
        for (var i in source.listSync()) {
          await i.delete(recursive: true);
        }
      } catch (e) {
        return e.toString();
      }
    }

    _runInit = false;
    _resetDownloadDb();
    downloading.clear();
    await init();
    return "ok";
  }

  ///读取数据, 获取未完成的下载和已下载的漫画ID
  Future<void> _getInfo() async {
    //读取数据
    var file = File("$path${pathSep}newDownload.json");
    if (!file.existsSync()) {
      await _saveInfo();
    } else {
      try {
        var json = const JsonDecoder().convert(file.readAsStringSync());
        for (var item in json["downloading"]) {
          downloading.add(
              downloadingItemFromMap(item, _onFinish, _onError, _saveInfo));
        }
      } catch (e, s) {
        LogManager.addLog(LogLevel.error, "IO",
            "Failed to read downloaded information\n$e\n$s");
        file.deleteSync();
        await _saveInfo();
      }
    }
  }

  Future<void> _initDb() async {
    var oldData = <String, DownloadedItem>{};
    if (!File("$path/download.db").existsSync()) {
      for (var entry in Directory(path!).listSync()) {
        if (entry is Directory) {
          var infoFile = File("${entry.path}/info.json");
          if (infoFile.existsSync()) {
            var id = entry.name;
            var json = infoFile.readAsStringSync();
            var time = infoFile.lastModifiedSync();
            var comic = _getComicFromJson(id, json, time);
            if (comic != null) {
              infoFile.delete();
              var directory = comic.name;
              int i = -1;
              while (entry is Directory) {
                try {
                  entry = entry.renameX(directory);
                  break;
                } catch (e) {
                  i++;
                  if (i > 20) {
                    // it seems that the error is unrelated to the directory name
                    Log.error("IO",
                        "Failed to rename directory: Trying rename ${entry.name} to ${comic.name}\n$e");
                    break;
                  }
                  directory = comic.name + i.toString();
                }
              }
              oldData[entry.name] = comic;
            }
          }
        }
      }
    }
    try {
      await DatabaseGateway.instance.isolateOp(_downloadDbPath, (db) {
        db.execute('''
          create table if not exists download (
            id text primary key,
            title text,
            subtitle text,
            time int,
            directory text,
            size int,
            json text
          )
        ''');
      });
      _downloadDbAvailable = true;
      for (var entry in oldData.entries) {
        await _addToDb(entry.value, entry.key);
      }
      await _reloadDownloadCache();
    } catch (e, s) {
      _resetDownloadDb();
      LogManager.addLog(LogLevel.error, "DownloadDb",
          "Failed to open download database: $e\n$s");
    }
  }

  void dispose() {
    _runInit = false;
    _saveTimer?.cancel();
    _saveTimer = null;
    _notifyTimer?.cancel();
    _notifyTimer = null;
    for (final item in downloading) {
      item.stop();
    }
    downloading.clear();
    _resetDownloadDb();
  }

  ///初始化下载管理器
  Future<void> init() async {
    if (_runInit) return;
    _runInit = true;
    await _getPath();
    await _getInfo();
    await _initDb();
  }

  Future<void> _saveQueue = Future.value();
  Timer? _saveTimer;
  Timer? _notifyTimer;
  bool _saveDirty = false;
  bool _notifyDirty = false;
  bool _finishing = false;

  void _scheduleNotify() {
    _notifyDirty = true;
    if (_notifyTimer != null) return;
    _notifyTimer = Timer(const Duration(milliseconds: 120), () {
      _notifyTimer = null;
      if (_notifyDirty) {
        _notifyDirty = false;
        notifyListeners();
      }
    });
  }

  Future<void> _flushSaveInfo() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _saveDirty = false;
    final snapshot = {
      "downloading": [for (final item in downloading) item.toMap()],
    };
    final targetPath = path;
    if (targetPath == null) return Future.value();

    String encoded;
    try {
      encoded = const JsonEncoder().convert(snapshot);
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "IO", "Failed to encode download queue: $e\n$s");
      return _saveQueue;
    }

    _saveQueue = _saveQueue.then((_) async {
      try {
        final targetFile = File("$targetPath${pathSep}newDownload.json");
        final tempFile = File("$targetPath${pathSep}newDownload.json.tmp");
        if (!await targetFile.parent.exists()) {
          await targetFile.parent.create(recursive: true);
        }
        await tempFile.writeAsString(encoded, flush: true);
        if (await targetFile.exists()) {
          await targetFile.delete();
        }
        await tempFile.rename(targetFile.path);
      } catch (e, s) {
        LogManager.addLog(LogLevel.error, "IO",
            "Failed to save download queue: $e\n$s");
      }
    });
    return _saveQueue;
  }

  ///储存当前的下载队列信息, 节流合并高频更新并串行原子写入避免卡死与截断
  Future<void> _saveInfo({bool immediate = false}) {
    if (immediate) {
      _notifyDirty = false;
      _notifyTimer?.cancel();
      _notifyTimer = null;
      notifyListeners();
      return _flushSaveInfo();
    }
    _scheduleNotify();
    _saveDirty = true;
    _saveTimer ??= Timer(const Duration(milliseconds: 250), () {
      _saveTimer = null;
      if (_saveDirty) {
        _flushSaveInfo();
      }
    });
    return _saveQueue;
  }

  /// move comic to first
  void moveToFirst(DownloadingItem item) {
    if (downloading.isEmpty ||
        downloading.first == item ||
        !downloading.contains(item)) {
      return;
    }
    pause();
    downloading.remove(item);
    downloading.addFirst(item);
    start();
    _saveInfo(immediate: true);
  }

  String generateId(String source, String id) {
    var comicSource = ComicSource.find(source);
    if (comicSource?.matchBriefIdReg != null) {
      id = RegExp(comicSource!.matchBriefIdReg!).firstMatch(id)!.group(1)!;
    }
    return switch (source) {
      'picacg' => id,
      'ehentai' => RegExp(r'/g/(\d+)/').firstMatch(id)?.group(1) ?? id,
      'jm' => 'jm${id.replaceFirst(RegExp(r'^jm'), '')}',
      'hitomi' =>
        'hitomi${RegExp(r'(\d+)\.html').firstMatch(id)?.group(1) ?? id}',
      'htmanga' => 'Ht$id',
      'nhentai' => 'nhentai${id.replaceFirst(RegExp(r'^(?:nhentai|nh)'), '')}',
      _ => "$source-$id",
    };
  }

  ///当一个下载任务完成时, 调用此函数
  void _onFinish() async {
    if (_finishing) return;
    if (downloading.isEmpty) {
      isDownloading = false;
      notifications.endProgress();
      return;
    }
    _finishing = true;
    try {
      var task = downloading.removeFirst();
      var downloadedItem = await task.toDownloadedItem();
      await _addToDb(downloadedItem, task.directory!);
      await _saveInfo(immediate: true);
      unawaited(task.saveChapterComments().catchError((e, s) {
        LogManager.addLog(
            LogLevel.error, "Download", "Failed to save chapter comments: $e");
      }));
      if (appdata.settings.length > 104 && appdata.settings[104] == "1") {
        unawaited(ComicCommentsHelper.fetchAndSave(downloadedItem));
      }
      StateController.findOrNull<DownloadPageLogic>()?.refresh();
      StateController.findOrNull(tag: "me_page_downloads")?.update();
      if (isDownloading && downloading.isNotEmpty) {
        //清除已完成的任务, 开始下一个任务
        downloading.first.start();
      } else if (downloading.isEmpty) {
        //标记状态为未在下载
        isDownloading = false;
        notifications.endProgress();
      }
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "DownloadManager._onFinish", "$e\n$s");
      isDownloading = false;
      _error = true;
      notifyListeners();
    } finally {
      _finishing = false;
    }
  }

  ///暂停下载
  void pause() {
    isDownloading = false;
    if (downloading.isNotEmpty) {
      downloading.first.pause();
    }
    notifyListeners();
  }

  ///出现错误时调用此函数
  void _onError() {
    pause();
    _error = true;
    notifications.sendNotification("下载出错".tl, "点击查看详情".tl);
    notifyListeners();
  }

  ///开始或继续下载
  void start() {
    if (downloading.isEmpty) {
      isDownloading = false;
      _error = false;
      notifyListeners();
      return;
    }
    _error = false;
    if (isDownloading) return;
    isDownloading = true;
    downloading.first.start();
    notifyListeners();
  }

  ///取消指定的下载
  void cancel(String id) {
    final wasDownloading = isDownloading;
    final targetIndex = downloading.toList().indexWhere((e) => e.id == id);
    if (targetIndex < 0) return;

    if (targetIndex == 0) {
      _error = false;
      downloading.first.stop();
      downloading.removeFirst();
    } else {
      downloading.removeWhere((element) => element.id == id);
    }

    if (downloading.isEmpty) {
      isDownloading = false;
      notifications.endProgress();
    } else if (targetIndex == 0 && wasDownloading) {
      isDownloading = true;
      downloading.first.start();
    } else if (targetIndex == 0) {
      isDownloading = false;
    }
    _saveInfo(immediate: true);
  }

  Future<DownloadedItem?> getComicOrNull(String id) async {
    return _getComicWithDb(id);
  }

  /// 更新已下载漫画的章节列表
  void updateComic(DownloadedItem item) {
    unawaited(
        _addToDb(item, item.directory ?? getDirectory(item.id), item.time));
  }

  ///删除已下载的漫画
  Future<void> delete(List<String> ids) async {
    for (var id in ids) {
      final directory = getDirectory(id);
      await _deleteFromDb(id);
      var comic = Directory("$path/$directory");
      try {
        await comic.delete(recursive: true);
      } catch (e) {
        if (e is PathNotFoundException) {
          //忽略
        } else {
          rethrow;
        }
      }
    }
    notifyListeners();
    StateController.findOrNull(tag: "me_page_downloads")?.update();
  }

  /// return error message when error, or null if success.
  Future<String?> deleteEpisode(DownloadedItem comic, int ep) async {
    try {
      if (comic.downloadedEps.length == 1) {
        return "Delete Error: only one downloaded episode";
      }
      if (Directory("$path/${getDirectory(comic.id)}/${ep + 1}").existsSync()) {
        Directory("$path/${getDirectory(comic.id)}/${ep + 1}")
            .deleteSync(recursive: true);
      }
      var size = Directory("$path/${getDirectory(comic.id)}").getMBSizeSync();
      comic.downloadedEps.remove(ep);
      comic.comicSize = size;
      await _addToDb(
          comic, comic.directory ?? getDirectory(comic.id), comic.time);
      return null;
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "IO", "$e/n$s");
      return e.toString();
    }
  }

  /// 获取漫画章节的长度, 适用于有章节的漫画
  Future<int> getEpLength(String id, int ep) async {
    var directory = Directory("$path/${getDirectory(id)}/$ep");
    var files = directory.list();
    return files.length;
  }

  /// 获取漫画的长度, 适用于无章节的漫画
  Future<int> getComicLength(String id) async {
    var directory = Directory("$path/${getDirectory(id)}");
    var files = directory.list();
    return await files.length - 1;
  }

  ///获取图片, 对于无章节的漫画, ep参数为0
  File getImage(String id, int ep, int index) {
    String downloadPath;
    if (ep == 0) {
      downloadPath = "$path/${getDirectory(id)}/";
    } else {
      downloadPath = "$path/${getDirectory(id)}/$ep/";
    }
    for (var file in Directory(downloadPath).listSync()) {
      if (file.uri.pathSegments.last.replaceFirst(RegExp(r"\..+"), "") ==
          index.toString()) {
        return file as File;
      }
    }
    throw Exception("File not found");
  }

  Future<File> getImageAsync(String id, int ep, int index) async {
    String downloadPath;
    if (ep == 0) {
      downloadPath = "$path/${getDirectory(id)}/";
    } else {
      downloadPath = "$path/${getDirectory(id)}/$ep/";
    }
    var fileName = _downloadedFileName["$id$ep$index"];
    if (fileName != null) {
      return File(downloadPath + fileName);
    }
    await for (var file in Directory(downloadPath).list()) {
      var i = file.uri.pathSegments.last.replaceFirst(RegExp(r"\..+"), "");
      if (i.isNum) {
        if (_downloadedFileName.length > 2000) {
          _downloadedFileName.remove(_downloadedFileName.keys.first);
        }
        _downloadedFileName["$id$ep$i"] = file.name;
      }
    }
    if (_downloadedFileName["$id$ep$index"] == null) {
      throw Exception("File not found");
    }
    return File(downloadPath + _downloadedFileName["$id$ep$index"]!);
  }

  static final _downloadedFileName = <String, String>{};

  ///获取封面, 所有漫画源通用
  File getCover(String id) {
    return File("$path/${getDirectory(id)}/cover.jpg");
  }
}

DownloadingItem downloadingItemFromMap(
    Map<String, dynamic> map,
    void Function() whenFinish,
    void Function() whenError,
    Future<void> Function() updateInfo) {
  switch (map["type"]) {
    case 0:
      return _LegacyScriptDownloading(PicDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]));
    case 1:
      final task = EhDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
      return task.downloadType == 0 ? _LegacyScriptDownloading(task) : task;
    case 2:
      return _LegacyScriptDownloading(JmDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]));
    case 3:
      return _LegacyScriptDownloading(HitomiDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]));
    case 4:
      return _LegacyScriptDownloading(DownloadingHtComic.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]));
    case 5:
      return _LegacyScriptDownloading(NhentaiDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]));
    case 6:
      if (map['archiveUrl'] is String) {
        return CustomArchiveDownloadingItem.fromMap(
            map, whenFinish, whenError, updateInfo, map['id']);
      }
      return CustomDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
    case 7:
      return FavoriteDownloading.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
    default:
      throw UnimplementedError();
  }
}

// Keep legacy IDs, directories and progress; only network loading uses scripts.
class _LegacyScriptDownloading extends DownloadingItem {
  _LegacyScriptDownloading(this._legacy)
      : super.fromMap(_legacy.toMap(), _legacy.onFinish, _legacy.onError,
            _legacy.updateInfo);

  DownloadingItem _legacy;
  ComicSource? _source;
  ComicInfoData? _info;
  final _chapterIds = <int, String?>{};
  int _generation = 0;

  String get sourceKey => type.name;

  String get comicId => switch (_legacy) {
        PicDownloadingItem item => item.comic.id,
        EhDownloadingItem item => item.gallery.link,
        JmDownloadingItem item => item.comic.id,
        HitomiDownloadingItem item => item.comic.id,
        DownloadingHtComic item => item.comic.id,
        NhentaiDownloadingItem item => item.comic.id,
        _ => throw StateError('Unsupported legacy download'),
      };

  @override
  String get title => _legacy.title;

  @override
  String get cover => _info?.cover ?? _legacy.cover;

  @override
  void start() async {
    final generation = ++_generation;
    // The manager sets its running flag after calling start().
    await Future<void>.value();
    if (generation != _generation) return;
    final source = ComicSource.find(sourceKey);
    if (source == null || source.isBuiltIn) {
      showToast(message: '${'请先添加对应漫画源'.tl}: $sourceKey');
      onError?.call();
      return;
    }
    super.start();
  }

  @override
  void pause() {
    _generation++;
    super.pause();
  }

  @override
  void stop() {
    _generation++;
    super.stop();
  }

  @override
  Future<void> onStart() async {
    final generation = _generation;
    final source = ComicSource.find(sourceKey);
    if (source == null || source.isBuiltIn) {
      throw '请先添加对应漫画源'.tl;
    }
    if (source.loadComicInfo == null || source.loadComicPages == null) {
      throw '漫画源不支持下载'.tl;
    }
    final res = await source.loadComicInfo!(comicId);
    if (generation != _generation) return;
    if (res.error) throw res.errorMessageWithoutNull;
    final info = res.data;
    final chapters = info.chapters?.allChapters;
    final oldMap = _legacy.toMap();
    final oldLinks = links;
    final slots = oldLinks?.keys.toList() ??
        (haveEps
            ? List<int>.from(oldMap['_downloadEps']).map((i) => i + 1).toList()
            : [0]);
    final refreshed = <int, List<String>>{};
    final ids = <int, String?>{};
    for (final slot in slots) {
      String? epId;
      if (haveEps) {
        if (_legacy case JmDownloadingItem item) {
          epId = item.comic.series[slot] ?? item.comic.id;
          if (chapters != null && !chapters.containsKey(epId)) {
            throw '旧下载章节与漫画源不匹配，已保留下载进度'.tl;
          }
        } else {
          epId = slot.toString();
          if (chapters == null || !chapters.containsKey(epId)) {
            throw '旧下载章节与漫画源不匹配，已保留下载进度'.tl;
          }
        }
      } else if (chapters != null) {
        if (chapters.length != 1) {
          throw '旧下载章节与漫画源不匹配，已保留下载进度'.tl;
        }
        epId = chapters.keys.single;
      }
      final pages = await source.loadComicPages!(comicId, epId);
      if (generation != _generation) return;
      if (pages.error) throw pages.errorMessageWithoutNull;
      // Existing page offsets must not silently point at a different page list.
      final hasProgress = downloadedPages > 0 ||
          (toBaseMap()['finishedTasks'] as List).isNotEmpty;
      if (oldLinks != null &&
          hasProgress &&
          oldLinks[slot]?.length != pages.data.length) {
        throw '漫画页数已变化，已保留旧下载文件和进度'.tl;
      }
      refreshed[slot] = pages.data;
      ids[slot] = epId;
    }
    if (!identical(source, ComicSource.find(sourceKey))) {
      throw '请先添加对应漫画源'.tl;
    }
    if (_legacy is PicDownloadingItem) {
      final titles =
          List.generate(chapters!.length, (i) => chapters[(i + 1).toString()]);
      if (titles.any((title) => title == null)) {
        throw '旧下载章节与漫画源不匹配，已保留下载进度'.tl;
      }
      _legacy = PicDownloadingItem.fromMap(
          {...oldMap, '_eps': titles.cast<String>()},
          onFinish!,
          onError!,
          updateInfo!,
          id);
    } else if (_legacy case JmDownloadingItem item) {
      if (item.comic.series.isEmpty) item.comic.series[1] = comicId;
    }
    _source = source;
    _info = info;
    _chapterIds
      ..clear()
      ..addAll(ids);
    links = refreshed;
    await super.onStart();
    await updateInfo?.call();
  }

  @override
  Future<Map<int, List<String>>> getLinks() async => links!;

  @override
  Future<Stream<DownloadProgress>> downloadImage(String link) async {
    if (!identical(_source, ComicSource.find(sourceKey))) {
      throw '请先添加对应漫画源'.tl;
    }
    final slot = links!.keys.elementAt(downloadingEp);
    return ImageManager()
        .getCustomImage(link, comicId, _chapterIds[slot] ?? comicId, sourceKey);
  }

  @override
  Future<void> downloadCover() async {
    final file = File('$path/cover.jpg');
    if (file.existsSync()) return;
    DownloadProgress? result;
    await for (final progress
        in ImageManager().getCustomThumbnail(cover, sourceKey, headers)) {
      if (progress.finished) result = progress;
    }
    if (result == null) {
      throw StateError('Cover download did not complete');
    }
    final bytes = result.data ?? await result.getFile().readAsBytes();
    await file.create(recursive: true);
    await file.writeAsBytes(bytes);
  }

  @override
  Map<String, dynamic> toMap() => {..._legacy.toMap(), ...toBaseMap()};

  @override
  Future<DownloadedItem> toDownloadedItem() async {
    _legacy.directory = directory;
    return await _legacy.toDownloadedItem();
  }
}

extension AddDownloadExt on DownloadManager {
  ///添加哔咔漫画下载
  void addPicDownload(ComicItem comic, List<int> downloadEps) {
    if (downloading.any((item) => item.id == comic.id)) return;
    downloading.addLast(PicDownloadingItem(
        comic, downloadEps, _onFinish, _onError, _saveInfo, comic.id));
    if (!isDownloading) {
      isDownloading = true;
      downloading.first.start();
    }
    _saveInfo();
  }

  ///添加E-Hentai下载
  void addEhDownload(Gallery gallery, [int type = 0]) {
    final id = getGalleryId(gallery.link);
    if (downloading.any((item) => item.id == id)) return;
    downloading.addLast(
        EhDownloadingItem(gallery, _onFinish, _onError, _saveInfo, id, type));
    if (!isDownloading) {
      isDownloading = true;
      downloading.first.start();
    }
    _saveInfo();
  }

  ///添加禁漫下载
  void addJmDownload(JmComicInfo comic, List<int> downloadEps) {
    final id = "jm${comic.id}";
    if (downloading.any((item) => item.id == id)) return;
    downloading.addLast(
        JmDownloadingItem(comic, downloadEps, _onFinish, _onError, _saveInfo, id));
    if (!isDownloading) {
      isDownloading = true;
      downloading.first.start();
    }
    _saveInfo();
  }

  ///添加Hitomi下载
  void addHitomiDownload(HitomiComic comic, String cover, String link) {
    final id = "hitomi${comic.id}";
    if (downloading.any((item) => item.id == id)) return;
    downloading.addLast(HitomiDownloadingItem(
        comic, cover, link, _onFinish, _onError, _saveInfo, id));
    if (!isDownloading) {
      isDownloading = true;
      downloading.first.start();
    }
    _saveInfo();
  }

  ///添加绅士漫画下载
  void addHtDownload(HtComicInfo comic) {
    final id = "Ht${comic.id}";
    if (downloading.any((item) => item.id == id)) return;
    downloading
        .addLast(DownloadingHtComic(comic, _onFinish, _onError, _saveInfo, id));
    if (!isDownloading) {
      isDownloading = true;
      downloading.first.start();
    }
    _saveInfo();
  }

  void addNhentaiDownload(NhentaiComic comic) {
    final id = "nhentai${comic.id}";
    if (downloading.any((item) => item.id == id)) return;
    downloading.addLast(
        NhentaiDownloadingItem(comic, _onFinish, _onError, _saveInfo, id));
    if (!isDownloading) {
      isDownloading = true;
      downloading.first.start();
    }
    _saveInfo();
  }

  void addCustomDownload(ComicInfoData comic, List<int> downloadEps,
      {String? archiveUrl}) {
    var id = generateId(comic.sourceKey, comic.comicId);
    if (downloading.any((item) => item.id == id)) return;
    if (archiveUrl != null) {
      final uri = Uri.tryParse(archiveUrl);
      if (uri == null ||
          uri.host.isEmpty ||
          !const ['http', 'https'].contains(uri.scheme)) {
        throw ArgumentError('Invalid archive URL');
      }
      if (isExists(id) || downloading.any((item) => item.id == id)) return;
      downloading.addLast(CustomArchiveDownloadingItem(
          comic, archiveUrl, _onFinish, _onError, _saveInfo, id));
    } else {
      downloading.addLast(CustomDownloadingItem(
          comic, downloadEps, _onFinish, _onError, _saveInfo, id));
    }
    if (!isDownloading) {
      isDownloading = true;
      downloading.first.start();
    }
    _saveInfo();
  }

  void addFavoriteDownload(FavoriteItem comic) {
    final source = comic.type.comicSource;
    if (source.isBuiltIn) throw "Comic Source Not Found: ${source.key}";
    var id = generateId(source.key, comic.target);
    if (downloading.any((item) => item.id == id)) return;
    downloading.addLast(
        FavoriteDownloading(comic, _onFinish, _onError, _saveInfo, id));
    if (!isDownloading) {
      isDownloading = true;
      downloading.first.start();
    }
    _saveInfo();
  }
}

DownloadedItem? _getComicFromJson(String id, String json, DateTime time,
    [String? directory]) {
  DownloadedItem comic;
  try {
    final data = jsonDecode(json);
    if (data is Map &&
        data['sourceKey'] is String &&
        data['comicId'] is String) {
      comic = CustomDownloadedItem.fromJson(Map<String, dynamic>.from(data));
    } else if (id.contains('-')) {
      comic = CustomDownloadedItem.fromJson(data);
    } else if (id.startsWith("jm")) {
      comic = DownloadedJmComic.fromMap(jsonDecode(json));
    } else if (id.startsWith("hitomi")) {
      comic = DownloadedHitomiComic.fromMap(jsonDecode(json));
    } else if (id.startsWith("nhentai")) {
      comic = NhentaiDownloadedComic.fromJson(jsonDecode(json));
    } else if (id.startsWith("Ht")) {
      comic = DownloadedHtComic.fromJson(jsonDecode(json));
    } else if (id.isNum) {
      comic = DownloadedGallery.fromJson(jsonDecode(json));
    } else {
      comic = DownloadedComic.fromJson(jsonDecode(json));
    }
    comic.time = time;
    comic.directory = directory;
    return comic;
  } catch (e, s) {
    LogManager.addLog(
        LogLevel.error, "IO", "Failed to get a downloaded comic info:\n$e\n$s");
    return null;
  }
}

abstract mixin class _DownloadDb {
  String? get path;

  String get _downloadDbPath => "$path/download.db";

  bool _downloadDbAvailable = false;
  bool _downloadDbWarningShown = false;
  Map<String, Map<String, Object?>> _downloadRecords = {};

  static final _cache = <String, String>{};

  bool _ensureDownloadDb() {
    if (_downloadDbAvailable) {
      return true;
    }
    if (!_downloadDbWarningShown) {
      _downloadDbWarningShown = true;
      LogManager.addLog(LogLevel.warning, "DownloadDb",
          "Download database is unavailable. Some download features are disabled.");
    }
    return false;
  }

  void _resetDownloadDb() {
    _downloadDbAvailable = false;
    _downloadRecords = {};
    _cache.clear();
  }

  Future<void> _reloadDownloadCache() async {
    final rows =
        await DatabaseGateway.instance.isolateOp(_downloadDbPath, (db) {
      return db
          .select('''
        select id, title, subtitle, time, directory, size, json from download
      ''')
          .map((row) => <String, Object?>{
                'id': row['id'],
                'title': row['title'],
                'subtitle': row['subtitle'],
                'time': row['time'],
                'directory': row['directory'],
                'size': row['size'],
                'json': row['json'],
              })
          .toList();
    });
    _downloadRecords = {
      for (final row in rows) row['id'] as String: row,
    };
  }

  Future<void> _addToDb(DownloadedItem item, String directory,
      [DateTime? time]) async {
    if (!_ensureDownloadDb()) {
      return;
    }
    final record = <String, Object?>{
      'id': item.id,
      'title': item.name,
      'subtitle': item.subTitle,
      'time': (time ?? DateTime.now()).millisecondsSinceEpoch,
      'directory': directory,
      'size': item.comicSize,
      'json': jsonEncode(item.toJson()),
    };
    await DatabaseGateway.instance.isolateOp(_downloadDbPath, (db) {
      db.execute('''
        insert or replace into download
        values (?,?,?,?,?,?,?)
      ''', [
        record['id'],
        record['title'],
        record['subtitle'],
        record['time'],
        record['directory'],
        record['size'],
        record['json'],
      ]);
    });
    _downloadRecords[item.id] = record;
    _cache.remove(item.id);
  }

  bool isExists(String id) {
    return _ensureDownloadDb() && _downloadRecords.containsKey(id);
  }

  Future<void> _deleteFromDb(String id) async {
    if (!_ensureDownloadDb()) {
      return;
    }
    await DatabaseGateway.instance.isolateOp(_downloadDbPath, (db) {
      db.execute('''
        delete from download
        where id = ?
      ''', [id]);
    });
    _downloadRecords.remove(id);
    _cache.remove(id);
  }

  DownloadedItem? _getComicWithDb(String id) {
    if (!_ensureDownloadDb()) {
      return null;
    }
    final record = _downloadRecords[id];
    return record == null ? null : _comicFromRecord(record);
  }

  DownloadedItem? _comicFromRecord(Map<String, Object?> record) {
    return _getComicFromJson(
      record['id'] as String,
      record['json'] as String,
      DateTime.fromMillisecondsSinceEpoch(record['time'] as int),
      record['directory'] as String?,
    );
  }

  int get total => _ensureDownloadDb() ? _downloadRecords.length : 0;

  /// order: time, title, subtitle, size
  List<DownloadedItem> getAll(
      [String order = 'time', String direction = 'desc']) {
    if (!_ensureDownloadDb()) {
      return [];
    }
    final records = _downloadRecords.values.toList();
    records.sort((a, b) {
      final result = switch (order) {
        'title' =>
          (a['title'] as String? ?? '').compareTo(b['title'] as String? ?? ''),
        'subtitle' => (a['subtitle'] as String? ?? '')
            .compareTo(b['subtitle'] as String? ?? ''),
        'size' => (a['size'] as num? ?? 0).compareTo(b['size'] as num? ?? 0),
        _ => (a['time'] as int).compareTo(b['time'] as int),
      };
      return direction == 'asc' ? result : -result;
    });
    return records
        .map(_comicFromRecord)
        .where((comic) => comic != null)
        .cast<DownloadedItem>()
        .toList();
  }

  String getDirectory(String id) {
    var directory = _cache[id];
    if (directory == null) {
      if (!_ensureDownloadDb()) {
        return _findAccurateDirectory(id);
      }
      final stored = _downloadRecords[id]?['directory'] as String?;
      if (stored == null) {
        throw Exception("Directory not found for id: $id");
      }
      directory = _findAccurateDirectory(stored);
      if (_cache.length > 50) {
        _cache.remove(_cache.keys.first);
      }
      _cache[id] = directory;
    }
    return directory;
  }

  String _findAccurateDirectory(String directory) {
    return sanitizeFileName(directory);
  }
}
