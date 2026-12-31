import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:pica_comic/network/http_client.dart';
import 'package:pica_comic/utils/extensions.dart';

class FileDownloader {
  final String url;
  final String savePath;
  final String? proxy;
  final int maxConcurrent;

  FileDownloader(this.url, this.savePath, this.proxy,
      {this.maxConcurrent = 4});

  int _currentBytes = 0;

  int _lastBytes = 0;

  late int _fileSize;

  final _dio = Dio();

  RandomAccessFile? _file;

  Future<void> _writeChain = Future.value();

  Timer? _speedTimer;

  int _kChunkSize = 16 * 1024 * 1024;

  bool _canceled = false;

  late List<_DownloadBlock> _blocks;

  Future<void> _writeStatus() async {
    final target = File("$savePath.download");
    final temp = File("$savePath.download.tmp");
    final content = _blocks.map((e) => e.toString()).join("\n");
    await temp.writeAsString(content, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    await temp.rename(target.path);
  }

  Future<void> _readStatus() async {
    var file = File("$savePath.download");
    if (!await file.exists()) {
      return;
    }

    var lines = (await file.readAsLines())
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    _blocks = lines.map((e) => _DownloadBlock.fromString(e)).toList();
  }

  /// create file and write empty bytes
  Future<void> _prepareFile() async {
    var file = File(savePath);
    if (await file.exists()) {
      if (_fileSize > 0 &&
          file.lengthSync() == _fileSize &&
          File("$savePath.download").existsSync()) {
        _file = await file.open(mode: FileMode.append);
        return;
      } else {
        await file.delete();
        final statusFile = File("$savePath.download");
        if (await statusFile.exists()) {
          await statusFile.delete();
        }
      }
    }

    await file.create(recursive: true);
    _file = await file.open(mode: FileMode.append);
    if (_fileSize > 0) {
      await _file!.truncate(_fileSize);
    }
  }

  CancelToken? _cancelToken;

  Future<void> _createTasks() async {
    var res = await _dio.head(
      url,
      options: Options(headers: const {"Accept-Encoding": "identity"}),
      cancelToken: _cancelToken,
    );
    var length = res.headers["content-length"]?.first;
    _fileSize = length == null ? 0 : (int.tryParse(length) ?? 0);
    if (_fileSize <= 0) {
      throw Exception("Unable to determine file size for resume download.");
    }

    await _prepareFile();

    if (File("$savePath.download").existsSync()) {
      try {
        await _readStatus();
      } catch (_) {
        _blocks = [];
      }
    } else {
      _blocks = [];
    }

    if (_blocks.isNotEmpty) {
      bool valid = true;
      int expectedStart = 0;
      for (final b in _blocks) {
        if (b.start != expectedStart ||
            b.end <= b.start ||
            b.end > _fileSize ||
            b.downloadedBytes < 0 ||
            b.downloadedBytes > b.end - b.start) {
          valid = false;
          break;
        }
        expectedStart = b.end;
      }
      if (!valid || expectedStart != _fileSize) {
        _blocks = [];
      }
    }

    if (_blocks.isNotEmpty) {
      _currentBytes = _blocks.fold<int>(
        0,
        (previousValue, element) => previousValue + element.downloadedBytes,
      );
      _lastBytes = _currentBytes;
    } else {
      if (_fileSize > 1024 * 1024 * 1024) {
        _kChunkSize = 64 * 1024 * 1024;
      } else if (_fileSize > 512 * 1024 * 1024) {
        _kChunkSize = 32 * 1024 * 1024;
      }

      _blocks = [];
      for (var i = 0; i < _fileSize; i += _kChunkSize) {
        var end = i + _kChunkSize;
        if (end > _fileSize) {
          _blocks.add(_DownloadBlock(i, _fileSize, 0, false));
        } else {
          _blocks.add(_DownloadBlock(i, end, 0, false));
        }
      }
      _currentBytes = 0;
      _lastBytes = 0;
      await _writeStatus();
    }
  }

  Stream<DownloadingStatus> start() {
    setProxy(proxy);
    var stream = StreamController<DownloadingStatus>();
    _download(stream);
    return stream.stream;
  }

  void _reportStatus(StreamController<DownloadingStatus> stream) {
    if (!stream.isClosed) {
      stream.add(DownloadingStatus(_currentBytes, _fileSize, 0));
    }
  }

  void _download(StreamController<DownloadingStatus> resultStream) async {
    _cancelToken = CancelToken();
    try {
      // get file size
      await _createTasks();

      if (_canceled) {
        await _writeChain;
        await _file?.close();
        _file = null;
        if (!resultStream.isClosed) {
          resultStream.close();
        }
        return;
      }

      // check if file is downloaded
      if (_fileSize > 0 && _currentBytes >= _fileSize) {
        await _file?.close();
        _file = null;
        final statusFile = File("$savePath.download");
        if (await statusFile.exists()) {
          await statusFile.delete();
        }
        _reportStatus(resultStream);
        if (!resultStream.isClosed) {
          resultStream.add(DownloadingStatus(_currentBytes, _fileSize, 0, true));
          resultStream.close();
        }
        return;
      }

      _reportStatus(resultStream);

      _speedTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (_canceled || resultStream.isClosed || _currentBytes >= _fileSize) {
          timer.cancel();
          return;
        }
        resultStream.add(DownloadingStatus(
          _currentBytes,
          _fileSize,
          _currentBytes - _lastBytes,
        ));
        _lastBytes = _currentBytes;
      });

      // start downloading
      await _scheduleDownload();
      await _writeChain;
      await _file?.close();
      _file = null;

      if (_canceled) {
        if (!resultStream.isClosed) {
          resultStream.close();
        }
        return;
      }

      // check if download is finished BEFORE deleting resume status file
      if (_currentBytes < _fileSize) {
        throw Exception("Download failed: Expected $_fileSize bytes, "
            "but only $_currentBytes bytes downloaded.");
      }

      final statusFile = File("$savePath.download");
      if (await statusFile.exists()) {
        await statusFile.delete();
      }

      if (!resultStream.isClosed) {
        resultStream.add(DownloadingStatus(_currentBytes, _fileSize, 0, true));
        resultStream.close();
      }
    } catch (e, s) {
      await _writeChain;
      await _file?.close();
      _file = null;
      if (!resultStream.isClosed) {
        resultStream.addError(e, s);
        resultStream.close();
      }
    } finally {
      _speedTimer?.cancel();
      _speedTimer = null;
    }
  }

  Future<void> _scheduleDownload() async {
    var tasks = <Future<void>>[];
    try {
      while (!_canceled) {
        if (tasks.length >= maxConcurrent) {
          await Future.any(tasks);
        }
        if (_canceled) break;
        final block = _blocks.firstWhereOrNull((element) =>
            !element.downloading &&
            element.end - element.start > element.downloadedBytes);
        if (block == null) {
          break;
        }
        block.downloading = true;
        late final Future<void> task;
        task = _fetchBlock(block).whenComplete(() {
          tasks.remove(task);
        });
        tasks.add(task);
      }
      await Future.wait(tasks);
    } catch (_) {
      _canceled = true;
      _cancelToken?.cancel();
      await Future.wait(tasks.map((t) => t.catchError((_) {})));
      rethrow;
    }
  }

  Future<void> _flushBuffer(_DownloadBlock block, List<int> chunk) {
    final completer = Completer<void>();
    _writeChain = _writeChain.then((_) async {
      try {
        if (_canceled || _file == null || chunk.isEmpty) {
          if (!completer.isCompleted) completer.complete();
          return;
        }
        final remaining = (block.end - block.start) - block.downloadedBytes;
        if (remaining <= 0) {
          if (!completer.isCompleted) completer.complete();
          return;
        }
        final toWrite = chunk.length > remaining ? chunk.sublist(0, remaining) : chunk;
        await _file!.setPosition(block.start + block.downloadedBytes);
        await _file!.writeFrom(toWrite);
        block.downloadedBytes += toWrite.length;
        _currentBytes += toWrite.length;
        await _writeStatus();
        if (!completer.isCompleted) completer.complete();
      } catch (e, s) {
        if (!completer.isCompleted) completer.completeError(e, s);
      }
    }).catchError((_) {});
    return completer.future;
  }

  Future<void> _fetchBlock(_DownloadBlock block) async {
    final start = block.start;
    final end = block.end;

    try {
      final rangeStart = start + block.downloadedBytes;
      if (start >= _fileSize || rangeStart >= end) {
        return;
      }

      var options = Options(
        responseType: ResponseType.stream,
        headers: {
          "Range": "bytes=$rangeStart-${end - 1}",
          "Accept": "*/*",
          // Must disable transparent compression so byte offsets remain exact.
          "Accept-Encoding": "identity",
        },
        preserveHeaderCase: true,
        validateStatus: (status) => status == 206 || status == 200,
      );
      var res = await _dio.get<ResponseBody>(
        url,
        options: options,
        cancelToken: _cancelToken,
      );
      if (_canceled) return;
      if (res.data == null) {
        throw Exception("Failed to block $start-$end");
      }
      if (res.statusCode == 200) {
        if (start != 0 || block.downloadedBytes != 0) {
          throw Exception("Server ignored Range header (returned HTTP 200)");
        }
      } else if (res.statusCode == 206) {
        final contentRange = res.headers.value("content-range");
        if (contentRange != null && !contentRange.startsWith("bytes $rangeStart-")) {
          throw Exception("Unexpected Content-Range: $contentRange (expected $rangeStart)");
        }
      } else {
        throw Exception("Unexpected HTTP ${res.statusCode} for block $start-$end");
      }

      var buffer = <int>[];
      await for (var data in res.data!.stream) {
        if (_canceled) return;
        buffer.addAll(data);
        if (buffer.length >= 64 * 1024) {
          final chunk = List<int>.from(buffer);
          buffer.clear();
          await _flushBuffer(block, chunk);
        }
      }

      if (buffer.isNotEmpty && !_canceled) {
        final chunk = List<int>.from(buffer);
        buffer.clear();
        await _flushBuffer(block, chunk);
      }
    } finally {
      block.downloading = false;
    }
  }

  Future<void> stop() async {
    _canceled = true;
    _cancelToken?.cancel();
    _speedTimer?.cancel();
    _speedTimer = null;
    try {
      await _writeChain;
    } finally {
      await _file?.close();
      _file = null;
    }
  }
}

class DownloadingStatus {
  /// The current downloaded bytes
  final int downloadedBytes;

  /// The total bytes of the file
  final int totalBytes;

  /// Whether the download is finished
  final bool isFinished;

  /// The download speed in bytes per second
  final int bytesPerSecond;

  const DownloadingStatus(
      this.downloadedBytes, this.totalBytes, this.bytesPerSecond,
      [this.isFinished = false]);

  @override
  String toString() {
    return "Downloaded: $downloadedBytes/$totalBytes ${isFinished ? "Finished" : ""}";
  }
}

class _DownloadBlock {
  final int start;
  final int end;
  int downloadedBytes;
  bool downloading;

  _DownloadBlock(this.start, this.end, this.downloadedBytes, this.downloading);

  @override
  String toString() {
    return "$start-$end-$downloadedBytes";
  }

  _DownloadBlock.fromString(String str)
      : start = int.parse(str.split("-")[0]),
        end = int.parse(str.split("-")[1]),
        downloadedBytes = int.parse(str.split("-")[2]),
        downloading = false;
}
