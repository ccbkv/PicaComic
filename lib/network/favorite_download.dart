import 'dart:async';

import 'package:pica_comic/foundation/image_manager.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/network/custom_download_model.dart';
import 'package:pica_comic/network/download.dart';
import 'package:pica_comic/network/download_model.dart';
import 'package:pica_comic/components/components.dart';

class FavoriteDownloading extends DownloadingItem{
  FavoriteDownloading(this.comic, super.whenFinish, super.onError,
      super.updateInfo, super.id, {super.type = DownloadType.favorite});

  FavoriteItem comic;

  DownloadingItem? downloadLogic;
  bool _stopped = false;
  bool _resolving = false;
  int _generation = 0;

  @override
  void start() async {
    if (_stopped) return;
    if (downloadLogic != null) {
      downloadLogic!.start();
      return;
    }
    if (_resolving) return;
    await onStart();
  }

  @override
  void pause() {
    _generation++;
    _resolving = false;
    downloadLogic?.pause();
    super.pause();
  }

  @override
  void stop() {
    _stopped = true;
    _generation++;
    _resolving = false;
    downloadLogic?.stop();
    super.stop();
  }

  @override
  Future<void> onStart() async {
    if (_stopped || _resolving) return;
    _resolving = true;
    final generation = ++_generation;
    try {
      final created = await _createDownloadLogic();
      if (_stopped || generation != _generation) return;
      final queue = DownloadManager().downloading;
      if (queue.isEmpty || !identical(queue.first, this)) return;
      downloadLogic = created;
      super.pause();
      queue.removeFirst();
      queue.addFirst(created);
      unawaited(updateInfo?.call() ?? Future.value());
      created.start();
    } catch (e, s) {
      if (_stopped || generation != _generation) return;
      Log.error("Download", "$e$s");
      showToast(message: e.toString());
      onError?.call();
    } finally {
      if (generation == _generation) {
        _resolving = false;
      }
    }
  }

  Future<DownloadingItem> _createDownloadLogic() async {
    final source = comic.type.comicSource;
    if (source.isBuiltIn) throw "Comic Source Not Found: ${source.key}";
    if (source.loadComicInfo == null || source.loadComicPages == null) {
      throw "Comic source ${source.name} does not support downloading";
    }
    final res = await source.loadComicInfo!(comic.target);
    if (res.error) throw res.errorMessageWithoutNull;
    final eps = List.generate(res.data.chapters?.length ?? 0, (i) => i);
    return CustomDownloadingItem(res.data, eps, onFinish, onError, updateInfo,
        DownloadManager().generateId(source.key, res.data.comicId));
  }

  @override
  String get cover => comic.coverPath;

  @override
  Future<Map<int, List<String>>> getLinks() => downloadLogic!.getLinks();

  @override
  String get title => comic.name;

  @override
  Map<String, dynamic> toMap() {
    return {
      "comic": comic.toJson(),
      ...toBaseMap()
    };
  }

  FavoriteDownloading.fromMap(Map<String, dynamic> json,
      DownloadProgressCallback whenFinish,
      DownloadProgressCallback whenError,
      DownloadProgressCallbackAsync updateInfo,
      String id)
      : comic = FavoriteItem.fromJson(json["comic"]),
        super.fromMap(json, whenFinish, whenError, updateInfo);

  @override
  FutureOr<DownloadedItem> toDownloadedItem() =>
      downloadLogic!.toDownloadedItem();

  @override
  Future<Stream<DownloadProgress>> downloadImage(String link) async {
    return downloadLogic!.downloadImage(link);
  }
}
