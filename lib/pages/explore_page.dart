import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/widgets/interactive/glass_button.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/network/base_comic.dart';
import 'package:pica_comic/network/res.dart';
import 'package:pica_comic/pages/category_comics_page.dart';
import 'package:pica_comic/pages/search_result_page.dart';
import 'package:pica_comic/pages/settings/settings_page.dart';
import 'package:pica_comic/utils/extensions.dart';
import 'package:pica_comic/utils/translations.dart';

class ExplorePage extends StatefulWidget {
  const ExplorePage({super.key});

  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage>
    with TickerProviderStateMixin, AutomaticKeepAliveClientMixin<ExplorePage> {
  late TabController controller;

  bool showFB = true;

  double location = 0;

  var pages = appdata.appSettings.explorePages;

  @override
  bool get wantKeepAlive => true; // 保持页面状态

  List<String> _allExplorePageTitles() {
    return ComicSource.sources
        .map((e) => e.explorePages)
        .expand((e) => e.map((e) => e.title))
        .toList();
  }

  void _syncPages() {
    final all = _allExplorePageTitles();
    pages = appdata.appSettings.explorePages
        .where((e) => e.isNotEmpty && all.contains(e))
        .toList();
  }

  TabController _createTabController(int length, {int initialIndex = 0}) {
    final safeIndex = length > 0 ? initialIndex.clamp(0, length - 1) : 0;
    final c = TabController(
      length: length,
      initialIndex: safeIndex,
      vsync: this,
    );
    c.addListener(() {
      if (c.indexIsChanging && mounted) {
        // 保存当前标签索引到PageStorage
        PageStorage.of(context).writeState(context, c.index,
            identifier: 'explore_tab_index');
      }
    });
    return c;
  }

  @override
  void initState() {
    super.initState();
    final all = _allExplorePageTitles();
    pages = appdata.appSettings.explorePages
        .where((e) => e.isNotEmpty && all.contains(e))
        .toList();
    if (pages.isEmpty && appdata.appSettings.explorePages.isNotEmpty) {
      if (appdata.appSettings.explorePages.first.isNum) {
        // is odd data, update
        appdata.appSettings.explorePages = all;
        pages = all;
        appdata.updateSettings();
      }
    }
    controller = _createTabController(pages.length);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    // 从PageStorage恢复之前保存的标签索引
    final savedIndex = PageStorage.of(context)
        .readState(context, identifier: 'explore_tab_index') as int?;
    if (savedIndex != null && savedIndex >= 0 && savedIndex < pages.length) {
      controller.index = savedIndex;
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void addPage() {
    showPopUpWidget(
        App.globalContext!,
        MultiPagesFilter(
          "探索页面".tl,
          77,
          _explorePages(),
          onChange: () {
            if (!mounted) return;
            setState(() {
              final oldController = controller;
              final prevTitle = (oldController.length > 0 &&
                      oldController.index >= 0 &&
                      oldController.index < pages.length)
                  ? pages[oldController.index]
                  : null;
              _syncPages();
              final newIndex =
                  prevTitle == null ? 0 : pages.indexOf(prevTitle);
              controller = _createTabController(
                pages.length,
                initialIndex: newIndex >= 0 ? newIndex : 0,
              );
              WidgetsBinding.instance.addPostFrameCallback((_) {
                oldController.dispose();
              });
            });
          },
        ));
  }

  Map<String, String> _explorePages() {
    return {
      for (var source in ComicSource.sources)
        for (var page in source.explorePages) page.title: page.title.tl
    };
  }

  Widget buildEmpty() {
    final hasAvailablePages = _explorePages().isNotEmpty;
    var msg = "没有探索页面".tl;
    msg += '\n';
    msg += hasAvailablePages ? "点击下方按钮添加要显示的探索页面".tl : "请添加一些源".tl;
    return NetworkError(
      message: msg,
      retry: hasAvailablePages
          ? addPage
          : () => App.globalContext!.to(() => const ComicSourceSettings()),
      withAppbar: false,
      buttonText: hasAvailablePages ? "添加".tl : "管理".tl,
    );
  }

  void refresh() {
    if (pages.isEmpty) return;
    int page = controller.index.clamp(0, pages.length - 1);
    String currentPageId = pages[page];
    StateController.findOrNull<SimpleController>(tag: currentPageId)?.refresh();
  }

  Widget buildFAB() => Material(
        color: Colors.transparent,
        child: enableLiquidGlassUi
            ? GlassIconActionButton(
                key: const Key("FAB"),
                icon: Icons.refresh,
                onTap: refresh,
                size: 56,
                blur: 16,
              )
            : FloatingActionButton(
                key: const Key("FAB"),
                onPressed: refresh,
                child: const Icon(Icons.refresh),
              ),
      );

  Tab buildTab(String i) {
    return Tab(text: i.tl, key: Key(i));
  }

  Widget buildBody(String i) => _SingleExplorePage(i, key: Key(i));

  @override
  Widget build(BuildContext context) {
    super.build(context); // 必须调用，以使AutomaticKeepAliveClientMixin生效

    if (pages.isEmpty) {
      return buildEmpty();
    }

    final bottomInset = bottomOverlayInsetOf(context);

    Widget tabBar = Material(
      child: AppTabBar(
        key: PageStorageKey(pages.toString()),
        tabs: pages.map((e) => buildTab(e)).toList(),
        controller: controller,
        actionButton: TabActionButton(
          icon: const Icon(Icons.add),
          text: "添加".tl,
          onPressed: addPage,
        ),
      ),
    );

    return Stack(
      children: [
        Positioned.fill(
            child: Column(
          children: [
            SizedBox(height: MediaQuery.of(context).padding.top),
            tabBar,
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: (notifications) {
                  if (notifications.metrics.axis == Axis.horizontal) {
                    if (!showFB) {
                      setState(() {
                        showFB = true;
                      });
                    }
                    return true;
                  }

                  var current = notifications.metrics.pixels;

                  if ((current > location && current != 0) && showFB) {
                    setState(() {
                      showFB = false;
                    });
                  } else if ((current < location || current == 0) && !showFB) {
                    setState(() {
                      showFB = true;
                    });
                  }

                  location = current;
                  return false;
                },
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: TabBarView(
                    controller: controller,
                    children: pages
                        .map((e) => _SingleExplorePage(
                              e,
                              key: PageStorageKey(e), // 使用PageStorageKey确保状态保存
                            ))
                        .toList(),
                  ),
                ),
              ),
            )
          ],
        )),
        Positioned(
          right: 16,
          bottom: 16 + bottomInset,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            reverseDuration: const Duration(milliseconds: 150),
            child: showFB ? buildFAB() : const SizedBox(),
            transitionBuilder: (widget, animation) {
              var tween = Tween<Offset>(
                  begin: const Offset(0, 1), end: const Offset(0, 0));
              return SlideTransition(
                position: tween.animate(animation),
                child: widget,
              );
            },
          ),
        )
      ],
    );
  }
}

class _SingleExplorePage extends StatefulWidget {
  const _SingleExplorePage(this.title, {super.key});

  final String title;

  @override
  State<_SingleExplorePage> createState() => _SingleExplorePageState();
}

class _SingleExplorePageState extends StateWithController<_SingleExplorePage> {
  ExplorePageData? data;

  bool loading = true;

  String? message;

  List<ExplorePagePart>? parts;

  String comicSourceKey = "";

  int key = 0;

  @override
  void initState() {
    super.initState();
    for (var source in ComicSource.sources) {
      for (var d in source.explorePages) {
        if (d.title == widget.title) {
          data = d;
          comicSourceKey = source.key;
          return;
        }
      }
    }
    loading = false;
    message = "Explore Page ${widget.title} Not Found!";
  }

  @override
  Widget build(BuildContext context) {
    final pageData = data;
    if (pageData == null) {
      return NetworkError(
        message: message ?? "Explore Page Not Found!",
        retry: () {},
        withAppbar: false,
      );
    }
    if (pageData.loadMultiPart != null) {
      return buildMultiPart();
    } else if (pageData.loadPage != null) {
      return buildComicList();
    } else if (pageData.loadMixed != null) {
      return _MixedExplorePage(
        pageData,
        comicSourceKey,
        key: ValueKey(key),
      );
    } else if (pageData.overridePageBuilder != null) {
      return Builder(
        builder: (context) {
          return pageData.overridePageBuilder!(context);
        },
        key: ValueKey(key),
      );
    } else {
      return const Center(
        child: Text("Empty Page"),
      );
    }
  }

  Widget buildComicList() =>
      _ComicList(data!.loadPage!, tag.toString(), comicSourceKey);

  void load() async {
    var res = await data!.loadMultiPart!();
    loading = false;
    if (mounted) {
      setState(() {
        if (res.error) {
          message = res.errorMessageWithoutNull;
        } else {
          parts = res.data;
        }
      });
    }
  }

  Widget buildMultiPart() {
    if (loading) {
      load();
      return const Center(
        child: CircularProgressIndicator(),
      );
    } else if (message != null) {
      return NetworkError(
        message: message!,
        retry: refresh,
        withAppbar: false,
      );
    } else {
      return buildPage();
    }
  }

  Widget buildPage() {
    return SmoothCustomScrollView(
      slivers: [
        ..._buildPage(),
        SliverToBoxAdapter(
          child: SizedBox(height: bottomOverlayInsetOf(context)),
        ),
      ],
    );
  }

  Iterable<Widget> _buildPage() sync* {
    for (var part in parts!) {
      yield* _buildExplorePagePart(part, comicSourceKey);
    }
  }

  @override
  Object? get tag => widget.title;

  @override
  void refresh() {
    final pageData = data;
    if (pageData == null) return;
    message = null;
    if (pageData.loadMultiPart != null) {
      setState(() {
        loading = true;
      });
    } else if (pageData.loadPage != null) {
      StateController.findOrNull<ComicsPageLogic>(tag: tag.toString())
          ?.refresh();
    } else {
      setState(() {
        key++;
      });
    }
  }
}

class _ComicList extends ComicsPage<BaseComic> {
  const _ComicList(this.builder, this.tag, this.sourceKey);

  @override
  final String tag;

  final ComicListBuilder builder;

  @override
  final String sourceKey;

  @override
  Future<Res<List<BaseComic>>> getComics(int i) {
    return builder(i);
  }

  @override
  String? get title => null;
}

class _MixedExplorePage extends StatefulWidget {
  const _MixedExplorePage(this.data, this.sourceKey, {super.key});

  final ExplorePageData data;

  final String sourceKey;

  @override
  State<_MixedExplorePage> createState() => _MixedExplorePageState();
}

class _MixedExplorePageState
    extends MultiPageLoadingState<_MixedExplorePage, Object> {
  Iterable<Widget> buildSlivers(BuildContext context, List<Object> data) sync* {
    List<BaseComic> cache = [];
    for (var part in data) {
      if (part is ExplorePagePart) {
        if (cache.isNotEmpty) {
          yield SliverGridComics(
            comics: (cache),
            sourceKey: widget.sourceKey,
          );
          yield const SliverToBoxAdapter(child: Divider());
          cache.clear();
        }
        yield* _buildExplorePagePart(part, widget.sourceKey);
        yield const SliverToBoxAdapter(child: Divider());
      } else {
        cache.addAll(part as List<BaseComic>);
      }
    }
    if (cache.isNotEmpty) {
      yield SliverGridComics(
        comics: (cache),
        sourceKey: widget.sourceKey,
      );
    }
  }

  @override
  Widget buildContent(BuildContext context, List<Object> data) {
    return SmoothCustomScrollView(
      slivers: [
        ...buildSlivers(context, data),
        if (haveNextPage) const ListLoadingIndicator().toSliver(),
        SliverToBoxAdapter(
          child: SizedBox(height: bottomOverlayInsetOf(context)),
        ),
      ],
    );
  }

  @override
  Future<Res<List<Object>>> loadData(int page) async {
    var res = await widget.data.loadMixed!(page);
    if (res.error) {
      return res;
    }
    for (var element in res.data) {
      if (element is! ExplorePagePart && element is! List<BaseComic>) {
        return const Res.error("function loadMixed return invalid data");
      }
    }
    return res;
  }
}

Iterable<Widget> _buildExplorePagePart(
    ExplorePagePart part, String sourceKey) sync* {
  Widget buildTitle(ExplorePagePart part) {
    return SliverToBoxAdapter(
      child: SizedBox(
        height: 60,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 5, 10),
          child: Row(
            children: [
              Text(
                part.title,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
              ),
              const Spacer(),
              if (part.viewMore != null)
                TextButton(
                  onPressed: () {
                    var context = App.mainNavigatorKey!.currentContext!;
                    if (part.viewMore!.startsWith("search:")) {
                      context.to(
                        () => SearchResultPage(
                          keyword: part.viewMore!.replaceFirst("search:", ""),
                          sourceKey: sourceKey,
                        ),
                      );
                    } else if (part.viewMore!.startsWith("category:")) {
                      var cp = part.viewMore!.replaceFirst("category:", "");
                      var c = cp.split('@').first;
                      String? p = cp.split('@').last;
                      if (p == c) {
                        p = null;
                      }
                      final categoryKey =
                          ComicSource.find(sourceKey)?.categoryData?.key;
                      if (categoryKey != null) {
                        context.to(
                          () => CategoryComicsPage(
                            category: c,
                            categoryKey: categoryKey,
                            param: p,
                          ),
                        );
                      }
                    }
                  },
                  child: Text("查看更多".tl),
                )
            ],
          ),
        ),
      ),
    );
  }

  Widget buildComics(ExplorePagePart part) {
    return SliverGridComics(comics: part.comics, sourceKey: sourceKey);
  }

  yield buildTitle(part);
  yield buildComics(part);
}
