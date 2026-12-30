import 'dart:math';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/components/category_selector.dart';
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:pica_comic/foundation/pair.dart';
import 'package:pica_comic/network/base_comic.dart';
import 'package:pica_comic/network/nhentai_network/nhentai_main_network.dart';
import 'package:pica_comic/network/res.dart';
import 'package:pica_comic/foundation/app_page_route.dart';
import 'package:pica_comic/pages/nhentai/nhentai_category_filter_dialog.dart';
import 'package:pica_comic/utils/extensions.dart';
import 'package:pica_comic/utils/tags_translation.dart';
import 'package:pica_comic/utils/translations.dart';

class _SearchPageComicList extends ComicsPage<BaseComic> {
  const _SearchPageComicList({
    super.key,
    required this.keyword,
    required this.options,
    required this.header,
    required this.sourceKey,
    this.selectedCategories = const [],
  });

  final String keyword;

  final List<String> options;

  final List<String> selectedCategories;

  @override
  final String sourceKey;

  @override
  final Widget header;

  int _getReadProgressPercent(History history) {
    if (history.maxPage != null && history.maxPage! > 0) {
      final progress = (history.page / history.maxPage! * 100).round();
      return progress.clamp(0, 100);
    }
    return history.page > 0 ? 100 : 0;
  }

  bool _shouldHideComic(BaseComic comic) {
    if (!appdata.appSettings.hideReadInList) return false;
    final history = HistoryManager().findSync(comic.id);
    if (history == null) return false;
    final threshold = appdata.appSettings.hideReadThresholdInList;
    return _getReadProgressPercent(history) >= threshold;
  }

  Future<Res<List<BaseComic>>> _searchSingleKeyword(
      String keyword, int page, ComicSource source) async {
    final loader = source.searchPageData!.loadPage!;

    // The script owns the request, including category filters.
    if (sourceKey == "picacg" && selectedCategories.isNotEmpty) {
      return await loader(keyword, page,
          [options.firstOrNull ?? 'dd', jsonEncode(selectedCategories)]);
    }
    return await loader(keyword, page, options);
  }

  @override
  Future<Res<List<BaseComic>>> getComics(int i) async {
    final source = ComicSource.find(sourceKey);
    if (source == null || source.isBuiltIn) {
      return Res.error("请先添加对应漫画源".tl);
    }
    if (source.searchPageData?.loadPage == null) {
      return Res.error("漫画源不支持搜索".tl);
    }

    final res = await _searchSingleKeyword(keyword, i, source);

    if (res.error || !appdata.appSettings.hideReadInList) {
      return res;
    }

    final filtered =
        res.data.where((comic) => !_shouldHideComic(comic)).toList();
    return Res<List<BaseComic>>(filtered, subData: res.subData);
  }

  @override
  String? get tag => "$sourceKey search page with $keyword";

  @override
  String? get title => null;
}

class SearchResultPage extends StatelessWidget {
  const SearchResultPage({
    super.key,
    required this.keyword,
    this.options = const [],
    required this.sourceKey,
  });

  final String keyword;

  final List<String> options;

  final String sourceKey;

  @override
  Widget build(BuildContext context) {
    var comicSource = ComicSource.find(sourceKey);
    if (comicSource == null || comicSource.isBuiltIn) {
      return Scaffold(body: NetworkError(
        message: "请先添加对应漫画源".tl,
        retry: () => Navigator.of(context).maybePop(),
        buttonText: "返回".tl,
      ));
    }
    var options = this.options;
    if (comicSource.searchPageData?.searchOptions != null) {
      var searchOptions = comicSource.searchPageData!.searchOptions!;
      if (searchOptions.length != options.length) {
        options = searchOptions.map((e) => e.defaultValue).toList();
      }
    }
    if (comicSource.searchPageData?.overrideSearchResultBuilder != null) {
      return comicSource.searchPageData!.overrideSearchResultBuilder!(
        keyword,
        options,
      );
    } else {
      return _SearchResultPage(
        keyword: keyword,
        options: options,
        sourceKey: sourceKey,
      );
    }
  }
}

class _SearchResultPage extends StatefulWidget {
  const _SearchResultPage({
    required this.keyword,
    required this.options,
    required this.sourceKey,
  });

  final String keyword;

  final List<String> options;

  final String sourceKey;

  @override
  State<_SearchResultPage> createState() => _SearchResultPageState();
}

class _SearchResultPageState extends State<_SearchResultPage> {
  var controller = TextEditingController();
  bool _showFab = true;
  late String keyword;
  List<String> selectedCategories = []; // 存储选中的分类
  String nhentaiCategoryFilterParam = '';

  OverlayEntry? get suggestionOverlay => suggestionsController.entry;
  late _SuggestionsController suggestionsController;
  late var sourceKey = widget.sourceKey;
  late var options = widget.options;

  @override
  void initState() {
    super.initState();
    sourceKey = widget.sourceKey;
    keyword = widget.keyword;
    options = widget.options;

    var plainKeyword = HistoryManager.getPlainSearchKeyword(widget.keyword);
    controller.text = plainKeyword;

    // 如果是禁漫天堂漫画源，自动添加屏蔽关键词
    if (sourceKey == "jm") {
      keyword = _addJmBlockingKeywords(keyword);
    }

    // 添加语言筛选
    if (!keyword.contains('language') &&
        ComicSource.find(sourceKey)?.searchPageData?.enableLanguageFilter ==
            true) {
      var lang = int.tryParse(appdata.settings[69]) ?? 0;
      if (lang != 0) {
        keyword += " language:${["chinese", "english", "japanese"][lang - 1]}";
      }
    }
    suggestionsController = _SuggestionsController(controller);
  }

  String _addJmBlockingKeywords(String originalKeyword) {
    // 如果没有禁漫天堂专用屏蔽关键词，直接返回
    if (appdata.jmBlockingKeyword.isEmpty) {
      return originalKeyword;
    }

    // 检查是否已经添加了屏蔽关键词部分
    var words = originalKeyword.trim().split(' ').where((s) => s.isNotEmpty);
    var userWords = <String>[];
    var jmBlockingSet = appdata.jmBlockingKeyword.toSet();

    for (var word in words) {
      if (word.startsWith('-') && jmBlockingSet.contains(word.substring(1))) {
        // is a blocking keyword, skip it
      } else {
        userWords.add(word);
      }
    }
    String cleanKeyword = userWords.join(' ');

    if (appdata.jmBlockingKeyword.isEmpty) {
      return cleanKeyword;
    }

    final blockingPart = appdata.jmBlockingKeyword.map((e) => " -$e").join("");
    return "$cleanKeyword$blockingPart";
  }

  @override
  void dispose() {
    if (suggestionOverlay != null) {
      suggestionsController.remove();
    }
    super.dispose();
  }

  void onChanged(String s) {
    suggestionsController.findSuggestions();
    if (suggestionOverlay != null) {
      if (suggestionsController.suggestions.isEmpty) {
        suggestionsController.remove();
      } else {
        suggestionsController.updateWidget();
      }
    } else if (suggestionsController.suggestions.isNotEmpty) {
      suggestionsController.entry = OverlayEntry(
        builder: (context) {
          final leftInset =
              RouteDisplayInsets.maybeOf(context)?.padding.left ?? 0.0;
          return Positioned(
            top: context.padding.top + 56 + 16,
            left: leftInset,
            right: 0,
            bottom: 0,
            child: Material(
              child: _Suggestions(
                controller: suggestionsController,
              ),
            ),
          );
        },
      );
      Overlay.of(context).insert(suggestionOverlay!);
    }
  }

  void update() {
    if (controller.text != keyword) {
      setState(() {
        keyword = controller.text;
      });
    }
  }

  String? _preferredSearchLanguage(String currentKeyword) {
    if (ComicSource.find(sourceKey)?.searchPageData?.enableLanguageFilter !=
        true) {
      return null;
    }
    if (currentKeyword.toLowerCase().contains('language:')) {
      return null;
    }
    final lang = int.tryParse(appdata.settings[69]) ?? 0;
    if (lang == 0) {
      return null;
    }
    return ["chinese", "english", "japanese"][lang - 1];
  }

  String _buildSearchKeyword(String input) {
    var newKeyword = input.trim();
    if (sourceKey == "jm") {
      newKeyword = _addJmBlockingKeywords(newKeyword);
    }

    final preferredLanguage = _preferredSearchLanguage(newKeyword);
    if (sourceKey == "nhentai" && nhentaiCategoryFilterParam.trim().isNotEmpty) {
      final filterQuery = buildNhentaiCategoryQueryFromParam(
        nhentaiCategoryFilterParam,
        preferredLanguage: preferredLanguage,
      );
      return [newKeyword, filterQuery]
          .where((element) => element.trim().isNotEmpty)
          .join(' ');
    }

    if (preferredLanguage != null) {
      return newKeyword.isEmpty
          ? "language:$preferredLanguage"
          : "$newKeyword language:$preferredLanguage";
    }
    return newKeyword;
  }

  void _submitSearch(String input) {
    suggestionsController.suggestions.clear();
    suggestionsController.remove();
    HistoryManager.addSearchHistory(input);
    final newKeyword = _buildSearchKeyword(input);
    if (newKeyword == keyword) {
      return;
    }
    setState(() {
      keyword = newKeyword;
      if (sourceKey == "picacg") {
        selectedCategories = [];
      }
    });
  }

  Widget _buildGlassTextAction({
    required String text,
    required VoidCallback onTap,
    EdgeInsetsGeometry padding =
        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
  }) {
    if (!enableLiquidGlassUi) {
      return TextButton(
        onPressed: onTap,
        child: Text(text),
      );
    }
    return GlassSurface(
      borderRadius: 16,
      onTap: onTap,
      padding: padding,
      child: Text(text),
    );
  }

  Widget _buildGlassIconAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    if (!enableLiquidGlassUi) {
      return Button.icon(
        icon: Icon(icon),
        onPressed: onTap,
      );
    }
    return GlassIconActionButton(
      icon: icon,
      tooltip: tooltip,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget trailing;
    final showCategoryFilterButton =
        sourceKey == "picacg" || sourceKey == "nhentai";
    if (context.width < 400) {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 为支持分类过滤的源添加分类过滤按钮
          if (showCategoryFilterButton)
            enableLiquidGlassUi
                ? _buildGlassTextAction(
                    text: "分类",
                    onTap: showCategoryFilter,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  )
                : Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: TextButton(
                      onPressed: showCategoryFilter,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.black,
                        padding:
                            const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      ),
                      child: const Text("分类"),
                    ),
                  ),
          if (showCategoryFilterButton) const SizedBox(width: 4),
          _buildGlassIconAction(
            icon: Icons.more_horiz,
            tooltip: "更多".tl,
            onTap: more,
          ),
        ],
      );
    } else {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 为支持分类过滤的源添加分类过滤按钮
          if (showCategoryFilterButton)
            enableLiquidGlassUi
                ? _buildGlassTextAction(
                    text: "分类过滤",
                    onTap: showCategoryFilter,
                  )
                : Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Theme.of(context).colorScheme.onSurface, width: 1.5),
                    ),
                    child: TextButton(
                      onPressed: showCategoryFilter,
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(context).colorScheme.onSurface,
                        padding:
                            const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      ),
                      child: const Text("分类过滤"),
                    ),
                  ),
          if (showCategoryFilterButton) const SizedBox(width: 4),
          _buildGlassIconAction(
            icon: Icons.dataset_outlined,
            tooltip: "切换源".tl,
            onTap: changeSource,
          ),
          const SizedBox(
            width: 4,
          ),
          _buildGlassIconAction(
            icon: Icons.tune,
            tooltip: "搜索选项".tl,
            onTap: showSearchOptions,
          ),
        ],
      );
    }

    if (App.isFluent) {
      return fluent.ScaffoldPage(
        content: NotificationListener<ScrollUpdateNotification>(
          onNotification: (notification) {
            if (suggestionsController.entry != null) {
              suggestionsController.remove();
            }
            final ScrollDirection direction = (notification.scrollDelta ?? 0) < 0
                ? ScrollDirection.forward
                : ScrollDirection.reverse;
            var showFab = _showFab;
            if (direction == ScrollDirection.reverse) {
              _showFab = false;
            } else if (direction == ScrollDirection.forward) {
              _showFab = true;
            }
            if (_showFab == showFab) return true;
            setState(() {});
            return false;
          },
          child: _SearchPageComicList(
            keyword: keyword,
            sourceKey: sourceKey,
            key: Key(keyword +
                options.toString() +
                sourceKey +
                selectedCategories.toString()),
            header: SliverPersistentHeader(
              pinned: _showFab && SmoothScrollProvider.isMouseScroll,
              floating: !SmoothScrollProvider.isMouseScroll,
              delegate: _SliverAppBarDelegate(
                minHeight: context.width > 600 ? 96.0 : 60.0,
                maxHeight: context.width > 600 ? 96.0 : 60.0,
                child: context.width > 600
                    ? Column(
                        children: [
                          SizedBox(height: 36.0),
                          Expanded(
                            child: FloatingSearchBar(
                              onSearch: (s) {
                                suggestionsController.suggestions.clear();
                                suggestionsController.remove();
                                HistoryManager.addSearchHistory(s);
                                String newKeyword = s;
                                // 如果是禁漫天堂漫画源，自动添加屏蔽关键词
                                if (sourceKey == "jm") {
                                  newKeyword = _addJmBlockingKeywords(newKeyword);
                                }
                                if (!newKeyword.contains('language') &&
                                    ComicSource.find(sourceKey)
                                            ?.searchPageData
                                            ?.enableLanguageFilter ==
                                        true) {
                                  var lang =
                                      int.tryParse(appdata.settings[69]) ?? 0;
                                  if (lang != 0) {
                                    newKeyword += " language:${[
                                      "chinese",
                                      "english",
                                      "japanese"
                                    ][lang - 1]}";
                                  }
                                }
                                if (newKeyword == keyword) return;
                                setState(() {
                                  keyword = newKeyword;
                                  selectedCategories = []; // 清空分类选择
                                });
                              },
                              controller: controller,
                              onChanged: onChanged,
                              trailing: trailing,
                            ),
                          ),
                        ],
                      )
                    : FloatingSearchBar(
                        onSearch: (s) {
                          suggestionsController.suggestions.clear();
                          suggestionsController.remove();
                          HistoryManager.addSearchHistory(s);
                          String newKeyword = s;
                          // 如果是禁漫天堂漫画源，自动添加屏蔽关键词
                          if (sourceKey == "jm") {
                            newKeyword = _addJmBlockingKeywords(newKeyword);
                          }
                          if (!newKeyword.contains('language') &&
                              ComicSource.find(sourceKey)
                                      ?.searchPageData
                                      ?.enableLanguageFilter ==
                                  true) {
                            var lang = int.tryParse(appdata.settings[69]) ?? 0;
                            if (lang != 0) {
                              newKeyword += " language:${[
                                "chinese",
                                "english",
                                "japanese"
                              ][lang - 1]}";
                            }
                          }
                          if (newKeyword == keyword) return;
                          setState(() {
                            keyword = newKeyword;
                            selectedCategories = []; // 清空分类选择
                          });
                        },
                        controller: controller,
                        onChanged: onChanged,
                        trailing: trailing,
                      ),
              ),
            ),
            options: options,
            selectedCategories: selectedCategories,
          ),
        ),
      );
    }
    return Scaffold(
      floatingActionButton: _showFab
          ? enableLiquidGlassUi
              ? GlassIconActionButton(
                  icon: Icons.search,
                  tooltip: "搜索".tl,
                  onTap: () {
                    var s = controller.text;
                    HistoryManager.addSearchHistory(s);
                    String newKeyword = s;
                    if (sourceKey == "jm") {
                      newKeyword = _addJmBlockingKeywords(newKeyword);
                    }
                    if (!newKeyword.contains('language') &&
                        ComicSource.find(sourceKey)
                                ?.searchPageData
                                ?.enableLanguageFilter ==
                            true) {
                      var lang = int.tryParse(appdata.settings[69]) ?? 0;
                      if (lang != 0) {
                        newKeyword += " language:${[
                          "chinese",
                          "english",
                          "japanese"
                        ][lang - 1]}";
                      }
                    }
                    if (newKeyword == keyword) return;
                    setState(() {
                      keyword = newKeyword;
                    });
                  },
                  size: 56,
                )
              : FloatingActionButton(
                  child: const Icon(Icons.search),
                  onPressed: () {
                    var s = controller.text;
                    HistoryManager.addSearchHistory(s);
                    String newKeyword = s;
                    // 如果是禁漫天堂漫画源，自动添加屏蔽关键词
                    if (sourceKey == "jm") {
                      newKeyword = _addJmBlockingKeywords(newKeyword);
                    }
                    if (!newKeyword.contains('language') &&
                        ComicSource.find(sourceKey)
                                ?.searchPageData
                                ?.enableLanguageFilter ==
                            true) {
                      var lang = int.tryParse(appdata.settings[69]) ?? 0;
                      if (lang != 0) {
                        newKeyword += " language:${[
                          "chinese",
                          "english",
                          "japanese"
                        ][lang - 1]}";
                      }
                    }
                    if (newKeyword == keyword) return;
                    setState(() {
                      keyword = newKeyword;
                    });
                  },
                )
          : null,
      body: NotificationListener<ScrollUpdateNotification>(
        onNotification: (notification) {
          if (suggestionsController.entry != null) {
            suggestionsController.remove();
          }
          final ScrollDirection direction = (notification.scrollDelta ?? 0) < 0
              ? ScrollDirection.forward
              : ScrollDirection.reverse;
          var showFab = _showFab;
          if (direction == ScrollDirection.reverse) {
            _showFab = false;
          } else if (direction == ScrollDirection.forward) {
            _showFab = true;
          }
          if (_showFab == showFab) return true;
          setState(() {});
          return false;
        },
        child: _SearchPageComicList(
          keyword: keyword,
          sourceKey: sourceKey,
          key: Key(keyword +
              options.toString() +
              sourceKey +
              selectedCategories.toString()),
          header: SliverPersistentHeader(
            pinned: _showFab && SmoothScrollProvider.isMouseScroll,
            floating: !SmoothScrollProvider.isMouseScroll,
            delegate: _SliverAppBarDelegate(
              minHeight: context.width > 600 ? 96.0 : 60.0,
              maxHeight: context.width > 600 ? 96.0 : 60.0,
              child: context.width > 600
                  ? Column(
                      children: [
                        SizedBox(height: 36.0),
                        Expanded(
                          child: FloatingSearchBar(
                            onSearch: (s) {
                              suggestionsController.suggestions.clear();
                              suggestionsController.remove();
                              HistoryManager.addSearchHistory(s);
                              String newKeyword = s;
                              // 如果是禁漫天堂漫画源，自动添加屏蔽关键词
                              if (sourceKey == "jm") {
                                newKeyword = _addJmBlockingKeywords(newKeyword);
                              }
                              if (!newKeyword.contains('language') &&
                                  ComicSource.find(sourceKey)
                                          ?.searchPageData
                                          ?.enableLanguageFilter ==
                                      true) {
                                var lang =
                                    int.tryParse(appdata.settings[69]) ?? 0;
                                if (lang != 0) {
                                  newKeyword += " language:${[
                                    "chinese",
                                    "english",
                                    "japanese"
                                  ][lang - 1]}";
                                }
                              }
                              if (newKeyword == keyword) return;
                              setState(() {
                                keyword = newKeyword;
                                selectedCategories = []; // 清空分类选择
                              });
                            },
                            controller: controller,
                            onChanged: onChanged,
                            trailing: trailing,
                          ),
                        ),
                      ],
                    )
                  : FloatingSearchBar(
                      onSearch: (s) {
                        suggestionsController.suggestions.clear();
                        suggestionsController.remove();
                        HistoryManager.addSearchHistory(s);
                        String newKeyword = s;
                        // 如果是禁漫天堂漫画源，自动添加屏蔽关键词
                        if (sourceKey == "jm") {
                          newKeyword = _addJmBlockingKeywords(newKeyword);
                        }
                        if (!newKeyword.contains('language') &&
                            ComicSource.find(sourceKey)
                                    ?.searchPageData
                                    ?.enableLanguageFilter ==
                                true) {
                          var lang = int.tryParse(appdata.settings[69]) ?? 0;
                          if (lang != 0) {
                            newKeyword += " language:${[
                              "chinese",
                              "english",
                              "japanese"
                            ][lang - 1]}";
                          }
                        }
                        if (newKeyword == keyword) return;
                        setState(() {
                          keyword = newKeyword;
                          selectedCategories = []; // 清空分类选择
                        });
                      },
                      controller: controller,
                      onChanged: onChanged,
                      trailing: trailing,
                    ),
            ),
          ),
          options: options,
          selectedCategories: selectedCategories,
        ),
      ),
    );
  }

  void more() {
    showMenu(
      context: context,
      elevation: 2,
      color: context.colorScheme.surface,
      position: RelativeRect.fromLTRB(
        MediaQuery.of(context).size.width - 48,
        56,
        0,
        0,
      ),
      items: [
        PopupMenuItem(
          value: 0,
          child: Text("切换源".tl),
        ),
        PopupMenuItem(
          value: 1,
          child: Text("搜索选项".tl),
        ),
      ],
    ).then((value) {
      if (value == 0) {
        changeSource();
      } else if (value == 1) {
        showSearchOptions();
      }
    });
  }

  void changeSource() {
    var sources =
        ComicSource.sources.where((e) => e.searchPageData != null).toList();
    String? sourceKey = this.sourceKey;
    showDialog(
      useSafeArea: false,
      context: context,
      builder: (context) {
        return StatefulBuilder(builder: (context, setState) {
          return ContentDialog(
            title: "切换源".tl,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < sources.length; i += 2)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 180,
                        child: RadioListTile<String>(
                          title: Text(sources[i].name),
                          value: sources[i].key,
                          groupValue: sourceKey,
                          onChanged: (value) {
                            setState(() {
                              sourceKey = value;
                            });
                          },
                        ),
                      ),
                      if (i + 1 < sources.length)
                        SizedBox(
                          width: 180,
                          child: RadioListTile<String>(
                            title: Text(sources[i + 1].name),
                            value: sources[i + 1].key,
                            groupValue: sourceKey,
                            onChanged: (value) {
                              setState(() {
                                sourceKey = value;
                              });
                            },
                          ),
                        ),
                    ],
                  )
              ],
            ),
            actions: [
              Button.filled(
                child: Text("确认".tl),
                onPressed: () {
                  if (sourceKey != null) {
                    context.pop();
                    var searchData =
                        ComicSource.find(sourceKey!)!.searchPageData!;
                    options = (searchData.searchOptions ?? [])
                        .map((e) => e.defaultValue)
                        .toList();
                    if (searchData.overrideSearchResultBuilder != null) {
                      this.context.off(() {
                        return SearchResultPage(
                          keyword: keyword,
                          options: options,
                          sourceKey: sourceKey!,
                        );
                      });
                    } else {
                      this.setState(() {
                        this.sourceKey = sourceKey!;
                      });
                    }
                  }
                },
              )
            ],
          );
        });
      },
    );
  }

  void showCategoryFilter() {
    if (sourceKey == "nhentai") {
      showDialog(
        context: context,
        builder: (context) => NhentaiCategoryFilterDialog(
          initialParam: nhentaiCategoryFilterParam,
          onConfirm: (nextParam) {
            setState(() {
              nhentaiCategoryFilterParam = nextParam;
              keyword = _buildSearchKeyword(controller.text);
            });
          },
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (context) => CategorySelectorDialog(
        categories: const [
          "嗶咔漢化",
          "全彩",
          "長篇",
          "同人",
          "短篇",
          "圓神領域",
          "碧藍幻想",
          "CG雜圖",
          "英語 ENG",
          "生肉",
          "純愛",
          "百合花園",
          "耽美花園",
          "偽娘哲學",
          "後宮閃光",
          "扶他樂園",
          "單行本",
          "姐姐系",
          "妹妹系",
          "SM",
          "性轉換",
          "足の恋",
          "人妻",
          "NTR",
          "強暴",
          "非人類",
          "艦隊收藏",
          "Love Live",
          "SAO 刀劍神域",
          "Fate",
          "東方",
          "WEBTOON",
          "禁書目錄",
          "歐美",
          "Cosplay",
          "重口地帶"
        ],
        initialSelectedCategories: selectedCategories,
        onCategoriesSelected: (newSelectedCategories) {
          setState(() {
            selectedCategories = newSelectedCategories;
          });
        },
      ),
    );
  }

  void showSearchOptions() {
    showDialog(
      context: context,
      useSafeArea: false,
      builder: (context) => _SearchOptions(
        current: options,
        sourceKey: sourceKey,
        onChanged: (options) {
          setState(() {
            this.options = options;
          });
        },
      ),
    );
  }
}

class _SliverAppBarDelegate extends SliverPersistentHeaderDelegate {
  _SliverAppBarDelegate(
      {required this.child, required this.maxHeight, required this.minHeight});

  final double minHeight;
  final double maxHeight;
  final Widget child;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    return SizedBox.expand(
      child: child,
    );
  }

  @override
  double get minExtent => minHeight;

  @override
  double get maxExtent => max(maxHeight, minHeight);

  @override
  bool shouldRebuild(SliverPersistentHeaderDelegate oldDelegate) {
    return maxHeight != oldDelegate.maxExtent ||
        minHeight != oldDelegate.minExtent;
  }
}

class _SuggestionsController {
  _SuggestionsState? _state;

  final TextEditingController controller;

  OverlayEntry? entry;

  void updateWidget() {
    _state?.update();
  }

  void remove() {
    entry?.remove();
    entry = null;
  }

  var suggestions = <Pair<String, TranslationType>>[];

  void findSuggestions() {
    var text = controller.text.split(" ").last;
    var suggestions = this.suggestions;

    suggestions.clear();

    bool check(String text, String key, String value) {
      if (text.removeAllBlank == "") {
        return false;
      }
      if (key.length >= text.length && key.substring(0, text.length) == text ||
          (key.contains(" ") &&
              key.split(" ").last.length >= text.length &&
              key.split(" ").last.substring(0, text.length) == text)) {
        return true;
      } else if (value.length >= text.length && value.contains(text)) {
        return true;
      }
      return false;
    }

    void find(Map<String, String> map, TranslationType type) {
      for (var element in map.entries) {
        if (suggestions.length > 200) {
          break;
        }
        if (check(text, element.key, element.value)) {
          suggestions.add(Pair(element.key, type));
        }
      }
    }

    find(TagsTranslation.femaleTags, TranslationType.female);
    find(TagsTranslation.maleTags, TranslationType.male);
    find(TagsTranslation.parodyTags, TranslationType.parody);
    find(TagsTranslation.characterTranslations, TranslationType.character);
    find(TagsTranslation.otherTags, TranslationType.other);
    find(TagsTranslation.mixedTags, TranslationType.mixed);
    find(TagsTranslation.languageTranslations, TranslationType.language);
    find(TagsTranslation.artistTags, TranslationType.artist);
    find(TagsTranslation.groupTags, TranslationType.group);
    find(TagsTranslation.cosplayerTags, TranslationType.cosplayer);
  }

  _SuggestionsController(this.controller);
}

class _Suggestions extends StatefulWidget {
  const _Suggestions({required this.controller});

  final _SuggestionsController controller;

  @override
  State<_Suggestions> createState() => _SuggestionsState();
}

class _SuggestionsState extends State<_Suggestions> {
  @override
  void dispose() {
    if (identical(widget.controller._state, this)) {
      widget.controller._state = null;
    }
    super.dispose();
  }

  void update() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    widget.controller._state = this;
    super.initState();
  }

  @override
  void didUpdateWidget(covariant _Suggestions oldWidget) {
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller._state = null;
      widget.controller._state = this;
    }
    super.didUpdateWidget(oldWidget);
  }

  @override
  Widget build(BuildContext context) {
    return buildSuggestions(context);
  }

  Widget buildSuggestions(BuildContext context) {
    bool showMethod = MediaQuery.of(context).size.width < 600;
    bool showTranslation = App.locale.languageCode == "zh";

    Widget buildItem(Pair<String, TranslationType> value) {
      var subTitle = TagsTranslation.translationTagWithNamespace(
          value.left, value.right.name);
      return ListTile(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: Text(
                value.left,
                maxLines: 2,
              ),
            ),
            if (!showMethod)
              const SizedBox(
                width: 12,
              ),
            if (!showMethod && showTranslation)
              Text(
                subTitle,
                style: TextStyle(
                    fontSize: 14, color: Theme.of(context).colorScheme.outline),
              )
          ],
        ),
        subtitle: (showMethod && showTranslation) ? Text(subTitle) : null,
        trailing: Text(
          value.right.name,
          style: const TextStyle(fontSize: 13),
        ),
        onTap: () => onSelected(value.left, value.right),
      );
    }

    return Column(
      children: [
        SizedBox(
          height: 32,
          child: Row(
            children: [
              const SizedBox(
                width: 32,
              ),
              Text("建议".tl),
              const Spacer(),
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  widget.controller.suggestions.clear();
                  widget.controller.remove();
                },
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.close,
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(
                width: 36,
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: widget.controller.suggestions.length,
            itemBuilder: (context, index) =>
                buildItem(widget.controller.suggestions[index]),
          ),
        )
      ],
    );
  }

  bool check(String text, String key, String value) {
    if (text.removeAllBlank == "") {
      return false;
    }
    if (key.length >= text.length && key.substring(0, text.length) == text ||
        (key.contains(" ") &&
            key.split(" ").last.length >= text.length &&
            key.split(" ").last.substring(0, text.length) == text)) {
      return true;
    } else if (value.length >= text.length && value.contains(text)) {
      return true;
    }
    return false;
  }

  void onSelected(String text, TranslationType? type) {
    var controller = widget.controller.controller;
    var words = controller.text.split(" ");
    if (words.length >= 2 &&
        check("${words[words.length - 2]} ${words[words.length - 1]}", text,
            text.translateTagsToCN)) {
      controller.text = controller.text.replaceLast(
          "${words[words.length - 2]} ${words[words.length - 1]}", "");
    } else {
      controller.text =
          controller.text.replaceLast(words[words.length - 1], "");
    }
    if (type != null) {
      controller.text += "${type.name}:$text ";
    } else {
      controller.text += "$text ";
    }
    widget.controller.suggestions.clear();
    widget.controller.remove();
  }
}

class _SearchOptions extends StatefulWidget {
  const _SearchOptions({
    required this.current,
    required this.sourceKey,
    required this.onChanged,
  });

  final List<String> current;

  final String sourceKey;

  final void Function(List<String>) onChanged;

  @override
  State<_SearchOptions> createState() => _SearchOptionsState();
}

class _SearchOptionsState extends State<_SearchOptions> {
  late SearchPageData data;

  var options = <String>[];

  @override
  void initState() {
    data = ComicSource.find(widget.sourceKey)!.searchPageData!;
    options = widget.sourceKey == 'ehentai'
        ? List<String>.of(widget.current)
        : widget.current;
    if (data.searchOptions != null &&
        options.length != data.searchOptions!.length) {
      options = data.searchOptions!.map((e) => e.defaultValue).toList();
    }
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return ContentDialog(
      title: "搜索选项".tl,
      content: buildSearchOptions(context),
      actions: [
        Button.filled(
          child: Text("确认".tl),
          onPressed: () {
            context.pop();
            widget.onChanged(options);
          },
        )
      ],
    );
  }

  Widget _buildOptionChip(BuildContext context, int index, MapEntry<String, String> e) {
    final multiSelect = widget.sourceKey == 'ehentai' &&
        data.searchOptions![index].type == 'multi-select';
    final selectedValues = <String>[];
    if (multiSelect) {
      final value = jsonDecode(options[index]);
      selectedValues.addAll(value is List
          ? value.map((e) => e.toString())
          : [value.toString()]);
    }
    final selected = multiSelect
        ? selectedValues.contains(e.key)
        : options[index] == e.key;
    return InkWell(
      onTap: () {
        setState(() {
          if (multiSelect) {
            if (selected) {
              selectedValues.remove(e.key);
            } else {
              selectedValues.add(e.key);
            }
            options[index] = jsonEncode(selectedValues);
          } else {
            options[index] = e.key;
          }
        });
      },
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          color: selected
              ? context.colorScheme.primaryContainer
              : context.colorScheme.primaryContainer.withOpacity(0.2),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(e.value.tl),
        ),
      ),
    );
  }

  Widget buildSearchOptions(BuildContext context) {
    var children = <Widget>[];
    if (data.customOptionsBuilder != null) {
      children.add(
        data.customOptionsBuilder!(context, options, (options) {
          this.options = options;
        }),
      );
    } else {
      final searchOptions = data.searchOptions ?? <SearchOptions>[];
      for (int i = 0; i < searchOptions.length; i++) {
        final option = searchOptions[i];
        if (data.enableLanguageFilter &&
            appdata.settings[69] != "0" &&
            option.label == "语言") {
          continue;
        }
        final optionContent = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              title: Text(option.label),
            ),
            if (widget.sourceKey == 'ehentai' && option.type == 'dropdown')
              Select(
                current: option.options[options[i]]?.tl,
                values: option.options.values.map((e) => e.tl).toList(),
                onTap: (index) {
                  setState(() {
                    options[i] = option.options.keys.elementAt(index);
                  });
                },
                minWidth: 96,
              ).paddingHorizontal(16)
            else
              Wrap(
                runSpacing: 8,
                spacing: 8,
                children: option.options.entries
                    .map((e) => _buildOptionChip(context, i, e))
                    .toList(),
              ).paddingHorizontal(16),
          ],
        );
        children.add(optionContent);
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ).paddingBottom(12);
  }
}
