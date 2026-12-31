import 'package:flutter/material.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/image_loader/cached_image.dart';
import 'package:pica_comic/network/download.dart';
import 'package:pica_comic/network/eh_network/eh_download_model.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:pica_comic/network/download_model.dart';
import 'package:pica_comic/components/components.dart';

const _allowLiquidGlassUi = false;

class DownloadingPage extends StatefulWidget {
  const DownloadingPage({Key? key}) : super(key: key);

  @override
  State<DownloadingPage> createState() => _DownloadingPageState();
}

class _DownloadingPageState extends State<DownloadingPage> {
  var comics = <DownloadingItem>[];

  @override
  void dispose() {
    downloadManager.removeListener(onChange);
    super.dispose();
  }

  @override
  void initState() {
    downloadManager.addListener(onChange);
    comics = List.from(downloadManager.downloading);
    super.initState();
  }

  void onChange() {
    if (!mounted) return;
    if (downloadManager.error) {
      setState(() {});
    } else if (downloadManager.downloading.length != comics.length) {
      rebuild();
    } else {
      key.currentState?.updateUi();
    }
  }

  void rebuild() {
    if (!mounted) return;
    key = GlobalKey<_DownloadingTileState>();
    setState(() {
      comics = List.from(downloadManager.downloading);
    });
  }

  var key = GlobalKey<_DownloadingTileState>();

  @override
  Widget build(BuildContext context) {
    final body = ListView.builder(
        itemCount: comics.length + 1,
        padding: EdgeInsets.zero,
        itemBuilder: (context, index) {
          if (index == 0) {
            String downloadStatus;
            if (downloadManager.isDownloading) {
              downloadStatus = " 下载中".tl;
            } else if (downloadManager.downloading.isNotEmpty) {
              downloadStatus = " 已暂停".tl;
            } else {
              downloadStatus = "";
            }

            String downloadTaskText = "@length 项下载任务".tlParams(
                {"length": downloadManager.downloading.length.toString()});

            String displayText = downloadManager.error
                ? "下载出错".tl
                : downloadTaskText + downloadStatus;
            final headerChild = Row(
              children: [
                const SizedBox(
                  width: 16,
                ),
                downloadManager.isDownloading
                    ? const Icon(
                        Icons.downloading,
                        color: Colors.blue,
                      )
                    : const Icon(
                        Icons.pause_circle_outline_outlined,
                        color: Colors.red,
                      ),
                const SizedBox(
                  width: 12,
                ),
                Text(displayText),
                const Spacer(),
                if (downloadManager.downloading.isNotEmpty)
                  (_allowLiquidGlassUi
                      ? GlassSurface(
                          borderRadius: 16,
                          onTap: () {
                            downloadManager.isDownloading
                                ? downloadManager.pause()
                                : downloadManager.start();
                            setState(() {});
                          },
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 8),
                          child: Text(
                            downloadManager.isDownloading
                                ? "暂停".tl
                                : (downloadManager.error ? "重试".tl : "继续".tl),
                          ),
                        )
                      : TextButton(
                          onPressed: () {
                            downloadManager.isDownloading
                                ? downloadManager.pause()
                                : downloadManager.start();
                            setState(() {});
                          },
                          child: downloadManager.isDownloading
                              ? Text("暂停".tl)
                              : (downloadManager.error
                                  ? Text("重试".tl)
                                  : Text("继续".tl)),
                        )),
                const SizedBox(
                  width: 16,
                ),
              ],
            );
            if (_allowLiquidGlassUi) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: GlassSurface(
                  borderRadius: 18,
                  height: 56,
                  child: headerChild,
                ),
              );
            }
            return Container(
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ),
                height: 48,
                child: headerChild);
          } else {
            final i = comics[index - 1];
            return _DownloadingTile(
              comic: i,
              cancel: () {
                showConfirmDialog(
                  context: context,
                  title: "取消".tl,
                  content: "取消下载任务?".tl,
                  onConfirm: () {
                    if (!mounted) return;
                    setState(() {
                      downloadManager.cancel(i.id);
                    });
                  },
                );
              },
              onComicPositionChange: rebuild,
              key: index == 1 ? key : ValueKey(i.id),
            );
          }
        });

    return PopUpWidgetScaffold(
      title: "下载管理器".tl,
      body: body,
    );
  }
}

class _DownloadingTile extends StatefulWidget {
  const _DownloadingTile({
    required this.comic,
    required this.cancel,
    required this.onComicPositionChange,
    super.key,
  });

  final DownloadingItem comic;

  final void Function() cancel;

  final void Function() onComicPositionChange;

  @override
  State<_DownloadingTile> createState() => _DownloadingTileState();
}

class _DownloadingTileState extends State<_DownloadingTile> {
  late DownloadingItem comic;

  double value = 0.0;
  int downloadPages = 0;
  int? pagesCount;
  int? speed;

  @override
  initState() {
    super.initState();
    comic = widget.comic;
    updateStatistic();
  }

  @override
  void didUpdateWidget(covariant _DownloadingTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.comic != comic) {
      setState(() {
        comic = widget.comic;
      });
    }
  }

  void updateStatistic() {
    if (DownloadManager().downloading.isEmpty ||
        comic != DownloadManager().downloading.first) {
      return;
    }
    comic = DownloadManager().downloading.first;
    speed = comic.currentSpeed;
    downloadPages = comic.downloadedPages;
    pagesCount = comic.totalPages;
    if (pagesCount == 0) {
      pagesCount = null;
    }
    if (pagesCount != null && pagesCount! > 0) {
      value = downloadPages / pagesCount!;
    }
  }

  void updateUi() {
    if (!mounted) return;
    setState(() {
      updateStatistic();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tileContent = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      child: SizedBox(
        height: 114,
        width: double.infinity,
        child: Row(
          children: [
            Container(
              width: 84,
              height: double.infinity,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: context.colorScheme.secondaryContainer,
              ),
              clipBehavior: Clip.antiAlias,
              child: AnimatedImage(
                image: CachedImageProvider(comic.cover,
                    headers: {"User-Agent": webUA}),
                width: 84,
                height: double.infinity,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    comic.title,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const Spacer(),
                  Text(
                    getProgressText(),
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(value: value),
                  const SizedBox(height: 4),
                ],
              ),
            ),
            const SizedBox(width: 4),
            SizedBox(
              width: 50,
              child: Column(
                children: [
                  const Spacer(),
                  _allowLiquidGlassUi
                      ? GlassIconActionButton(
                          icon: Icons.close,
                          tooltip: "取消".tl,
                          onTap: widget.cancel,
                        )
                      : IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: widget.cancel,
                        ),
                  const Spacer(),
                  _allowLiquidGlassUi
                      ? GlassIconActionButton(
                          icon: Icons.vertical_align_top,
                          tooltip: "置顶".tl,
                          onTap: () {
                            DownloadManager().moveToFirst(comic);
                            widget.onComicPositionChange();
                          },
                        )
                      : IconButton(
                          icon: const Icon(Icons.vertical_align_top),
                          onPressed: () {
                            DownloadManager().moveToFirst(comic);
                            widget.onComicPositionChange();
                          },
                        ),
                  const Spacer(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (_allowLiquidGlassUi) {
      return GlassSurface(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        borderRadius: 20,
        child: tileContent,
      );
    }
    return tileContent;
  }

  String _bytesToSize(int bytes) {
    if (bytes < 1024) {
      return "$bytes B";
    } else if (bytes < 1024 * 1024) {
      return "${(bytes / 1024).toStringAsFixed(2)} KB";
    } else if (bytes < 1024 * 1024 * 1024) {
      return "${(bytes / 1024 / 1024).toStringAsFixed(2)} MB";
    } else {
      return "${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB";
    }
  }

  String getProgressText() {
    if (pagesCount == null) {
      final queue = DownloadManager().downloading;
      if (queue.isNotEmpty && comic == queue.first) {
        return "获取图片信息...".tl;
      } else {
        return "";
      }
    }

    String speedInfo = "";
    if (speed != null) {
      speedInfo = "${_bytesToSize(speed!)}/s";
    }

    String status = "${"已下载".tl}$downloadPages/$pagesCount";

    if (comic is EhDownloadingItem
        && (comic as EhDownloadingItem).downloadType != 0) {
      status = "${_bytesToSize(downloadPages).split(' ').first}"
          "/${_bytesToSize(pagesCount!)}";
    }

    return "$status  $speedInfo";
  }
}
