import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pica_comic/foundation/image_manager.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/utils/extensions.dart';
import 'package:pica_comic/utils/file_type.dart';
import 'package:pica_comic/utils/io_extensions.dart';
import 'package:pica_comic/utils/translations.dart';

import '../base.dart';
import 'app_dio.dart';
import 'download.dart';

abstract class DownloadedItem {
  ///漫画源
  DownloadType get type;

  ///漫画名
  String get name;

  ///章节
  List<String> get eps;

  ///已下载的章节
  List<int> get downloadedEps;

  ///标识符
  String get id;

  ///副标题, 通常为作者
  String get subTitle;

  ///大小
  double? get comicSize;

  ///下载的时间
  DateTime? time;

  /// tags
  List<String> get tags;

  Map<String, dynamic> toJson();

  set comicSize(double? value);

  String? directory;
}

enum DownloadType {
  picacg,
  ehentai,
  jm,
  hitomi,
  htmanga,
  nhentai,
  other,
  favorite;

  ComicType toComicType() => switch (this) {
        picacg => ComicType.picacg,
        ehentai => ComicType.ehentai,
        jm => ComicType.jm,
        hitomi => ComicType.hitomi,
        htmanga => ComicType.htManga,
        nhentai => ComicType.nhentai,
        other => ComicType.other,
        favorite => ComicType.other,
      };
}

typedef DownloadProgressCallback = void Function();

typedef DownloadProgressCallbackAsync = Future<void> Function();

abstract class DownloadingItem with _TransferSpeedMixin {
  ///完成时调用
  final DownloadProgressCallback? onFinish;

  ///出现错误时调用
  final DownloadProgressCallback? onError;

  ///更新下载信息
  final DownloadProgressCallbackAsync? updateInfo;

  ///标识符, 对于哔咔和eh, 直接使用其提供的漫画id, 禁漫开头加jm, hitomi开头加hitomi
  final String id;

  ///类型
  DownloadType type;

  /// run function start will cause this increasing by 1
  ///
  /// this is used for preventing running multiple downloading function at the same time
  int _runtimeKey = 0;

  int _retryTimes = 0;

  Timer? _retryTimer;

  String? directory;

  String get path {
    var downloadPath = DownloadManager().path!;
    return "$downloadPath/$directory";
  }

  /// headers for downloading cover
  Map<String, String> get headers => {};

  int _downloadedNum = 0;

  int _downloadingEp = 0;

  /// index of downloading episode
  ///
  /// Attention, this is used for array indexing, so it starts with 0
  int get downloadingEp => _downloadingEp;

  int index = 0;

  /// all image urls
  Map<int, List<String>>? links;

  int get allowedLoadingNumber => int.tryParse(appdata.settings[79]) ?? 6;

  DownloadingItem(this.onFinish, this.onError, this.updateInfo, this.id,
      {required this.type});

  Future<void> downloadCover() async {
    var file = File("$path/cover.jpg");
    if (file.existsSync()) {
      return;
    }
    var dio = logDio();
    var res = await dio.get<Uint8List>(cover,
        options: Options(responseType: ResponseType.bytes, headers: headers));
    if (file.existsSync()) {
      file.deleteSync();
    }
    file.createSync(recursive: true);
    file.writeAsBytesSync(res.data!);
  }

  /// retry when error
  Future<void> retry() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    final key = _runtimeKey;
    _retryTimes++;
    if (_retryTimes > 4) {
      onError?.call();
      _retryTimes = 0;
    } else {
      _retryTimer = Timer(Duration(seconds: 2 << _retryTimes), () {
        _retryTimer = null;
        if (_runtimeKey == key &&
            DownloadManager().isDownloading &&
            identical(DownloadManager().downloading.firstOrNull, this)) {
          start();
        }
      });
    }
  }

  @mustCallSuper
  FutureOr<void> onStart() {
    if (directory == null) {
      if(DownloadManager().isExists(id)) {
        directory = DownloadManager().getDirectory(id);
      } else {
      directory = findValidDirectoryName(DownloadManager().path!, title);
      Directory(path).createSync(recursive: true);
      }
    }
  }

  final _downloading = <String, _ImageDownloadWrapper>{};
  final _inFlightKeys = <String>{};
  final _existingStemsCache = <int, Set<String>>{};
  bool _scheduling = false;
  bool _rescheduleRequested = false;
  int _lastProgressNotifyMs = 0;

  void _notifyProgressThrottled() {
    if (totalPages <= 0) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastProgressNotifyMs < 500) return;
    _lastProgressNotifyMs = now;
    notifications.sendProgressNotification(downloadedPages, totalPages,
        "下载中".tl, "${downloadManager.downloading.length} Tasks");
  }

  Future<void> _addDownloading(String link, int ep, int index, int key) async {
    final taskKey = "$ep:$index";
    if (_runtimeKey != key || _inFlightKeys.contains(taskKey)) return;
    final existing = _downloading[taskKey];
    if (existing != null && existing.error == null) return;

    var downloadTo = haveEps ? "$path/$ep" : path;
    var basename = index.toString();

    _inFlightKeys.add(taskKey);
    try {
      final stream = await downloadImage(link);
      if (_runtimeKey != key) {
        // Cancel immediately if task was paused/stopped while opening stream.
        final sub = stream.listen((_) {}, onError: (_) {});
        unawaited(sub.cancel());
        return;
      }
      _downloading[taskKey] = _ImageDownloadWrapper(
        stream,
        downloadTo,
        basename,
        onData,
        (success) {
          if (_runtimeKey != key) return;
          if (success) {
            _existingStemsCache[ep]?.add(index.toString());
            unawaited(_scheduleTasks(ep, this.index, key).catchError((e, s) {
              LogManager.addLog(
                  LogLevel.error, "Download", "Schedule error: $e\n$s");
            }));
          }
        },
      );
    } finally {
      _inFlightKeys.remove(taskKey);
    }
  }

  Future<void> _scheduleTasks(int ep, int index, int key) async {
    if (_runtimeKey != key || links == null) return;
    if (_scheduling) {
      _rescheduleRequested = true;
      return;
    }
    _scheduling = true;
    try {
      do {
        _rescheduleRequested = false;
        if (_runtimeKey != key || links == null) break;
        final urls = links![ep];
        if (urls == null) break;
        final limit = allowedLoadingNumber.clamp(1, 16);
        int active = 0;
        for (int i = index; i < urls.length; i++) {
          if (_runtimeKey != key) break;
          final taskKey = "$ep:$i";
          if (_hasExistingPageFile(ep, i)) {
            continue;
          }
          if (_inFlightKeys.contains(taskKey)) {
            active++;
            if (active >= limit) break;
            continue;
          }
          var task = _downloading[taskKey];
          if (task == null || task.error != null) {
            await _addDownloading(urls[i], ep, i, key);
            if (_runtimeKey != key) break;
            active++;
          } else if (!task.isFinished) {
            active++;
          }
          if (active >= limit) {
            break;
          }
        }
      } while (_rescheduleRequested && _runtimeKey == key);
    } finally {
      _scheduling = false;
    }
  }

  Set<String> _getExistingStems(int ep) {
    final cached = _existingStemsCache[ep];
    if (cached != null) return cached;
    final stems = <String>{};
    if (directory == null || directory!.isEmpty) return stems;
    final dirPath = haveEps ? "$path/$ep" : path;
    final dir = Directory(dirPath);
    if (dir.existsSync()) {
      try {
        for (final entity in dir.listSync()) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.last;
          final dot = name.indexOf('.');
          if (dot > 0 && name.endsWith('.tmp')) continue;
          final stem = dot >= 0 ? name.substring(0, dot) : name;
          try {
            if (entity.lengthSync() > 0) {
              stems.add(stem);
            }
          } catch (_) {}
        }
      } catch (_) {}
    }
    _existingStemsCache[ep] = stems;
    return stems;
  }

  bool _hasExistingPageFile(int ep, int pageIndex) {
    return _getExistingStems(ep).contains(pageIndex.toString());
  }

  /// begin or continue downloading
  void start() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    _runtimeKey++;
    _existingStemsCache.clear();
    _inFlightKeys.clear();
    var currentKey = _runtimeKey;
    try {
      await onStart();
      if (_runtimeKey != currentKey) return;

      // get image links and cover
      links ??= await getLinks();
      if (_runtimeKey != currentKey) return;
      _notifyProgressThrottled();
      await downloadCover();
      if (_runtimeKey != currentKey) return;
      runRecorder();

      // download images
      while (_downloadingEp < links!.length && currentKey == _runtimeKey) {
        int ep = links!.keys.elementAt(_downloadingEp);
        var urls = links![ep]!;
        if (index < 0 || index > urls.length) {
          index = 0;
        }
        // Populate existing stems once per chapter (O(N) instead of O(N^2)).
        _getExistingStems(ep);
        while (index < urls.length && currentKey == _runtimeKey) {
          final taskKey = "$ep:$index";
          // Verify resumed pages actually exist on disk without retaining dummy wrappers.
          if (_hasExistingPageFile(ep, index)) {
            _downloading.remove(taskKey);
            index++;
            _downloadedNum = (_downloadedNum + 1).clamp(0, totalPages);
            continue;
          }
          if (_downloading[taskKey]?.isFinished == true &&
              !_hasExistingPageFile(ep, index)) {
            _downloading.remove(taskKey);
          }
          _notifyProgressThrottled();
          await _scheduleTasks(ep, index, currentKey);
          if (currentKey != _runtimeKey) return;
          var task = _downloading[taskKey];
          if (task == null) {
            throw Exception("Task not started");
          }
          await task.wait();
          if (currentKey != _runtimeKey) return;
          if (task.error != null) {
            _downloading.remove(taskKey);
            throw task.error!;
          }
          if (!task.isFinished) {
            _downloading.remove(taskKey);
            throw Exception("Task not finished");
          }
          _retryTimes = 0;
          _downloading.remove(taskKey);
          _existingStemsCache[ep]?.add(index.toString());
          index++;
          _downloadedNum = (_downloadedNum + 1).clamp(0, totalPages);
          updateInfo?.call();
        }
        if (currentKey != _runtimeKey) return;
        _downloading.clear();
        _existingStemsCache.remove(ep);
        index = 0;
        _downloadingEp++;
        updateInfo?.call();
      }

      // finish downloading
      if (currentKey != _runtimeKey) return;
      if (DownloadManager().downloading.firstOrNull != this) return;
      _stopAllTasks();
      onFinish?.call();
    } catch (e, s) {
      if (currentKey != _runtimeKey) return;
      LogManager.addLog(LogLevel.error, "Download", "$e\n$s");
      retry();
    }
  }

  void _stopAllTasks() {
    _inFlightKeys.clear();
    final entries = List.of(_downloading.entries);
    for (var entry in entries) {
      if (!entry.value.isFinished) {
        entry.value.cancel();
        _downloading.remove(entry.key);
      }
    }
  }

  /// pause downloading
  void pause() {
    _runtimeKey++;
    _retryTimer?.cancel();
    _retryTimer = null;
    stopRecorder();
    notifications.endProgress();
    _stopAllTasks();
    _existingStemsCache.clear();
  }

  /// stop downloading
  void stop() {
    _runtimeKey++;
    _retryTimer?.cancel();
    _retryTimer = null;
    stopRecorder();
    _stopAllTasks();
    _existingStemsCache.clear();
    notifications.endProgress();
    if (downloadManager.isExists(id)) {
      if (links == null) return;
      var comicPath = "$path/";
      for (var ep in links!.keys.toList()) {
        try {
          var dir = Directory(comicPath + ep.toString());
          if (dir.existsSync()) {
            dir.deleteSync(recursive: true);
          }
        } catch (e) {
          LogManager.addLog(
              LogLevel.warning, "Download", "Failed to delete ep dir: $e");
        }
      }
    } else if (directory != null && directory!.isNotEmpty) {
      try {
        var dir = Directory(path);
        if (dir.existsSync()) {
          unawaited(dir.delete(recursive: true).catchError((e) {
            LogManager.addLog(
                LogLevel.warning, "Download", "Failed to delete dir: $e");
            return dir;
          }));
        }
      } catch (e) {
        LogManager.addLog(
            LogLevel.warning, "Download", "Failed to delete dir: $e");
      }
    }
  }

  Map<String, dynamic> toBaseMap() {
    Map<String, List<String>>? convertedData;
    if (links != null) {
      convertedData = {};
      links!.forEach((key, value) {
        convertedData![key.toString()] = value;
      });
    }

    return {
      "id": id,
      "type": type.index,
      "_downloadedNum": _downloadedNum,
      "_downloadingEp": _downloadingEp,
      "index": index,
      "links": convertedData,
      "directory": directory,
      "finishedTasks": _downloading.entries
          .where((element) => element.value.isFinished)
          .map((e) => e.key)
          .toList(),
    };
  }

  Map<String, dynamic> toMap();

  DownloadingItem.fromMap(
      Map<String, dynamic> map, this.onFinish, this.onError, this.updateInfo)
      : id = map["id"],
        type = DownloadType.values[map["type"]],
        _downloadedNum = map["_downloadedNum"],
        _downloadingEp = map["_downloadingEp"],
        index = map["index"],
        links = null {
    var data = map["links"] as Map<String, dynamic>?;
    if (data != null) {
      links = {};
      data.forEach((key, value) {
        links![int.parse(key)] = List<String>.from(value);
      });
    }
    directory = map["directory"];
    // Resume verifies completed pages directly from disk via _getExistingStems,
    // so we don't allocate stale finished wrappers for legacy finishedTasks.
  }

  /// get all image links
  ///
  /// key - episode number(starts with 1), value - image links in this episode
  ///
  /// if platform don't have episode, this only have one key: 0.
  Future<Map<int, List<String>>> getLinks();

  /// whether this platform have episode
  bool get haveEps =>
      type != DownloadType.ehentai &&
      type != DownloadType.hitomi &&
      type != DownloadType.htmanga &&
      type != DownloadType.nhentai;

  Future<Stream<DownloadProgress>> downloadImage(String link);

  ///获取封面链接
  String get cover;

  ///总共的图片数量
  int get totalPages => links?.totalLength ?? 0;

  ///已下载的图片数量
  int get downloadedPages => _downloadedNum;

  ///标题
  String get title;

  @override
  bool operator ==(Object other) {
    if (other is DownloadingItem) {
      return id == other.id;
    } else {
      return false;
    }
  }

  @override
  int get hashCode => id.hashCode;

  FutureOr<DownloadedItem> toDownloadedItem();

  Future<void> saveChapterComments() async {}

  @override
  String toString() {
    return "$id: $downloadedPages/$totalPages";
  }
}

class _ImageDownloadWrapper {
  final Stream<DownloadProgress> stream;

  final String path;

  final String fileBaseName;

  final void Function(int length)? onReceiveData;

  final void Function(bool success)? onFinished;

  Object? error;

  bool isFinished = false;

  bool _canceled = false;

  bool _settled = false;

  StreamSubscription<DownloadProgress>? _subscription;

  void _completeWaiters() {
    final pending = List.of(completers);
    completers.clear();
    for (final c in pending) {
      if (!c.isCompleted) c.complete(this);
    }
  }

  void _settle({bool notify = true}) {
    if (_settled) return;
    _settled = true;
    final sub = _subscription;
    _subscription = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((_) {}));
    }
    if (!isFinished && error == null && !_canceled) {
      error = Exception("Failed to download image");
    }
    if (notify && !_canceled) {
      onFinished?.call(isFinished && error == null);
    }
    _completeWaiters();
  }

  void cancel() {
    _canceled = true;
    final sub = _subscription;
    _subscription = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((_) {}));
    }
    _settled = true;
    _completeWaiters();
  }

  _ImageDownloadWrapper(
    this.stream,
    this.path,
    this.fileBaseName,
    this.onReceiveData,
    this.onFinished,
  ) {
    listen();
  }

  void listen() {
    var last = 0;
    var handling = false;
    _subscription = stream.listen(
      (progress) async {
        if (_canceled || _settled || handling) return;
        onReceiveData?.call(progress.currentBytes - last);
        last = progress.currentBytes;
        if (!progress.finished) return;
        handling = true;
        try {
          var data = progress.data ?? await progress.getFile().readAsBytes();
          if (_canceled || _settled) return;
          if (data.isEmpty) {
            throw Exception("Downloaded image data is empty");
          }
          var type = detectFileType(data);
          var file = File("$path/$fileBaseName${type.ext}");
          var tmpFile = File("${file.path}.tmp");
          if (!await tmpFile.parent.exists()) {
            await tmpFile.parent.create(recursive: true);
          }
          await tmpFile.writeAsBytes(data, flush: true);
          if (_canceled || _settled) {
            try {
              if (await tmpFile.exists()) await tmpFile.delete();
            } catch (_) {}
            return;
          }
          if (await file.exists()) {
            await file.delete();
          }
          await tmpFile.rename(file.path);
          isFinished = true;
          _settle();
        } catch (e) {
          error = e;
          _settle();
        }
      },
      onError: (Object e) {
        if (_canceled || _settled) return;
        error = e;
        _settle();
      },
      onDone: () {
        if (_canceled || _settled || handling) return;
        _settle();
      },
      cancelOnError: true,
    );
  }

  var completers = <Completer<_ImageDownloadWrapper>>[];

  Future<_ImageDownloadWrapper> wait() {
    if (isFinished || error != null || _canceled || _settled) {
      return Future.value(this);
    }
    var completer = Completer<_ImageDownloadWrapper>();
    completers.add(completer);
    return completer.future;
  }
}

abstract mixin class _TransferSpeedMixin {
  int _bytesSinceLastSecond = 0;

  int _currentSpeed = 0;

  int get currentSpeed => _currentSpeed;

  Timer? timer;

  void onData(int length) {
    if (timer == null) return;
    _bytesSinceLastSecond += length;
  }

  void onNextSecond(Timer t) {
    _currentSpeed = _bytesSinceLastSecond;
    _bytesSinceLastSecond = 0;
    DownloadManager().notifyListeners();
  }

  void runRecorder() {
    if (timer != null) {
      timer!.cancel();
    }
    timer = Timer.periodic(const Duration(seconds: 1), onNextSecond);
  }

  void stopRecorder() {
    timer?.cancel();
    timer = null;
  }
}
