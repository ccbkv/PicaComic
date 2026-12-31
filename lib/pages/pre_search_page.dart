import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:pica_comic/foundation/pair.dart';
import 'package:pica_comic/pages/comic_page.dart';
import 'package:pica_comic/pages/search_result_page.dart';
import 'package:pica_comic/pages/settings/settings_page.dart';
import 'package:pica_comic/pages/aggregated_search_page.dart';
import 'package:pica_comic/utils/app_links.dart';
import 'package:pica_comic/utils/extensions.dart';
import 'package:pica_comic/utils/tags_translation.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:sliver_tools/sliver_tools.dart';



class _FloatingSearchBar extends StatefulWidget {
  const _FloatingSearchBar(
      {Key? key,
      required this.supportingText,
      required this.onFinish,
      required this.controller,
      this.onChanged,
      this.focusNode})
      : super(key: key);

  final void Function(String) onFinish;
  final String supportingText;
  final TextEditingController controller;
  final void Function(String)? onChanged;
  final FocusNode? focusNode;

  @override
  State<_FloatingSearchBar> createState() => _FloatingSearchBarState();
}

class _FloatingSearchBarState extends State<_FloatingSearchBar> {
  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    var padding = 12.0;
    return Container(
      padding: EdgeInsets.fromLTRB(padding, 0, padding, 0),
      margin: const EdgeInsets.symmetric(horizontal: 12) +
          const EdgeInsets.only(top: 8),
      width: double.infinity,
      height: 48,
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(32),
      ),
      child: Row(children: [
        Tooltip(
          message: "返回".tl,
          child: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.pop(),
          ),
        ),
        Expanded(
          child: Center(
            child: TextField(
              controller: widget.controller,
              onChanged: (s) {
                if (s.length <= 1) {
                  setState(() {});
                }
                widget.onChanged?.call(s);
              },
              focusNode: widget.focusNode,
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: widget.supportingText,
                hintStyle: textTheme.bodyLarge?.apply(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              textInputAction: TextInputAction.search,
              onSubmitted: widget.onFinish,
            ),
          ),
        ),
        if (widget.controller.text.isNotEmpty)
          Tooltip(
            message: "clear",
            child: IconButton(
              icon: const Icon(Icons.clear_rounded),
              iconSize: 18,
              onPressed: () {
                setState(() {
                  widget.controller.text = "";
                });
              },
            ),
          ),
        Tooltip(
          message: "search",
          child: IconButton(
            icon: const Icon(Icons.search),
            onPressed: () {
              widget.onFinish(widget.controller.text);
            },
          ),
        ),
      ]),
    );
  }
}

class _GlassFloatingSearchBar extends StatefulWidget {
  const _GlassFloatingSearchBar({
    required this.supportingText,
    required this.onFinish,
    required this.controller,
    this.onChanged,
    this.focusNode,
  });

  final void Function(String) onFinish;
  final String supportingText;
  final TextEditingController controller;
  final void Function(String)? onChanged;
  final FocusNode? focusNode;

  @override
  State<_GlassFloatingSearchBar> createState() =>
      _GlassFloatingSearchBarState();
}

class _GlassFloatingSearchBarState extends State<_GlassFloatingSearchBar> {
  bool _hasText = false;

  void _syncHasText() {
    final next = widget.controller.text.isNotEmpty;
    if (next != _hasText && mounted) {
      setState(() => _hasText = next);
    }
  }

  @override
  void initState() {
    super.initState();
    _hasText = widget.controller.text.isNotEmpty;
    widget.controller.addListener(_syncHasText);
  }

  @override
  void didUpdateWidget(covariant _GlassFloatingSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncHasText);
      _hasText = widget.controller.text.isNotEmpty;
      widget.controller.addListener(_syncHasText);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncHasText);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;

    // Use lightweight GlassSurface instead of GlassSearchableBottomBar wrapped
    // in ListenableBuilder, which triggered heavy shader captures and repeated
    // full rebuilds on every focus/selection change (causing desktop hangs).
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12) +
          const EdgeInsets.only(top: 8),
      child: GlassSurfaceLite(
        borderRadius: 32,
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        backgroundColor:
            colorScheme.primaryContainer.withValues(alpha: isDark ? 0.28 : 0.36),
        child: Row(
          children: [
            Tooltip(
              message: "返回".tl,
              child: IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.pop(),
              ),
            ),
            Expanded(
              child: Center(
                child: TextField(
                  controller: widget.controller,
                  focusNode: widget.focusNode,
                  onChanged: widget.onChanged,
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    hintText: widget.supportingText,
                    hintStyle: textTheme.bodyLarge?.apply(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  textInputAction: TextInputAction.search,
                  onSubmitted: widget.onFinish,
                ),
              ),
            ),
            if (_hasText)
              Tooltip(
                message: "clear",
                child: IconButton(
                  icon: const Icon(Icons.clear_rounded),
                  iconSize: 18,
                  onPressed: () {
                    widget.controller.clear();
                    widget.onChanged?.call('');
                  },
                ),
              ),
            Tooltip(
              message: "search",
              child: IconButton(
                icon: const Icon(Icons.search),
                onPressed: () => widget.onFinish(widget.controller.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PreSearchController extends StateController {
  String target = '';

  SearchPageData get searchPageData =>
      ComicSource.find(target)!.searchPageData!;

  var options = <String>[];

  var suggestions = <Pair<String, TranslationType>>[];

  String? language;

  bool limitHistory = true;

    int aggregatedSearchMode = 0; // 0: disabled, 1: separate, 2: merged

  Timer? _suggestionsDebounce;

  void debounceSuggestions(void Function() callback) {
    _suggestionsDebounce?.cancel();
    _suggestionsDebounce = Timer(const Duration(milliseconds: 150), callback);
  }

  void updateOptions() {
    for (var source in ComicSource.sources) {
      if (source.key == target &&
          source.searchPageData?.searchOptions != null) {
        options = List.generate(
          source.searchPageData!.searchOptions!.length,
          (index) => source.searchPageData!.searchOptions![index].defaultValue,
        );
      }
    }
  }

  void updateTarget(String i) {
    target = i;
    updateOptions();
    update();
  }

  PreSearchController() {
    var searchSource = <String>[];
    for (var source in ComicSource.sources) {
      if (source.searchPageData != null) {
        searchSource.add(source.key);
      }
    }
    if (searchSource.isEmpty) return;
    if (!searchSource.contains(appdata.appSettings.initialSearchTarget)) {
      appdata.appSettings.initialSearchTarget = searchSource.first;
      appdata.updateSettings();
    }
    target = appdata.appSettings.initialSearchTarget;
    updateOptions();
  }


  @override
  void dispose() {
    _suggestionsDebounce?.cancel();
    super.dispose();
  }
  }

class PreSearchPage extends StatelessWidget {
  PreSearchPage({String initialValue = "", super.key})
      : controller = TextEditingController(text: initialValue);

  final TextEditingController controller;

  final searchController = StateController.put(PreSearchController());

  Iterable<ComicSource> get comicSources =>
      ComicSource.sources.where((element) => element.searchPageData != null);

  final FocusNode _focusNode = FocusNode();

  void search([String? s, String? type]) {
    if (comicSources.isEmpty) return;
    var keyword = (s ?? controller.text).trim();

    HistoryManager.addSearchHistory(s ?? controller.text);

    if (searchController.language != null &&
        searchController.searchPageData.enableLanguageFilter) {
      // 在添加语言筛选前，先移除掉可能存在的 language: 部分
      // 主要是为了解决强迫症
      final languagePattern = RegExp(r'\s*language:\w+');
      keyword = keyword.replaceAll(languagePattern, '').trim();
      keyword += " language:${searchController.language}";
    }

    var context = App.mainNavigatorKey!.currentContext!;

    if (searchController.aggregatedSearchMode != 0) {
      // 聚合搜索
      context.to(
                () => AggregatedSearchPage(
          keyword: keyword,
          displayMode: searchController.aggregatedSearchMode,
        ),
      );
    } else {
      context.to(
        () => SearchResultPage(
          keyword: keyword,
          sourceKey: type ?? searchController.target,
          options: searchController.options,
        ),
      );
    }
  }

  void findSuggestions() {
    if (comicSources.isEmpty) return;
    var text = controller.text.split(" ").last;
    var suggestions = searchController.suggestions;

    suggestions.clear();

    if (canHandle(controller.text)) {
      suggestions.add(Pair("**URL**", TranslationType.other));
    } else {
      var text = controller.text;

      for (var comicSource in ComicSource.sources) {
        if (comicSource.idMatcher?.hasMatch(text) ?? false) {
          suggestions
              .add(Pair("**${comicSource.key}**", TranslationType.other));
        }
      }
    }

    if (!searchController.searchPageData.enableTagsSuggestions) return;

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

  @override
  Widget build(BuildContext context) {
    if (App.isFluent) {
      return fluent.ScaffoldPage(
        content: Column(
          children: [
            SizedBox(
              height: MediaQuery.of(context).padding.top,
            ),
            Builder(
              builder: (context) => _FloatingSearchBar(
                supportingText: '${'搜索'.tl} / ${'链接'.tl} / ID',
                onFinish: (s) {
                  // if (s == "") return;
                  search();
                },
                controller: controller,
                onChanged: (s) {
                  searchController.debounceSuggestions(() {
                    findSuggestions();
                    searchController.update([1, 100]);
                  });
                },
                focusNode: _focusNode,
              ),
            ),
            const SizedBox(
              height: 8,
            ),
            buildBody(context)
          ],
        ),
      );
    }
    return Scaffold(
      floatingActionButton: enableLiquidGlassUi
          ? GlassIconActionButton(
              icon: Icons.search,
              tooltip: '搜索'.tl,
              onTap: search,
              size: 56,
            )
          : FloatingActionButton(
              onPressed: search,
              child: const Icon(Icons.search),
            ),
      body: Column(
        children: [
          SizedBox(
            height: MediaQuery.of(context).padding.top,
          ),
          Builder(
            builder: (context) => enableLiquidGlassUi
                ? _GlassFloatingSearchBar(
                    supportingText: '${'搜索'.tl} / ${'链接'.tl} / ID',
                    onFinish: (s) {
                      search();
                    },
                    controller: controller,
                    onChanged: (s) {
                      searchController.debounceSuggestions(() {
                        findSuggestions();
                        searchController.update([1, 100]);
                      });
                    },
                    focusNode: _focusNode,
                  )
                : _FloatingSearchBar(
                    supportingText: '${'搜索'.tl} / ${'链接'.tl} / ID',
                    onFinish: (s) {
                      // if (s == "") return;
                      search();
                    },
                    controller: controller,
                    onChanged: (s) {
                      searchController.debounceSuggestions(() {
                        findSuggestions();
                        searchController.update([1, 100]);
                      });
                    },
                    focusNode: _focusNode,
                  ),
          ),
          const SizedBox(
            height: 8,
          ),
          buildBody(context)
        ],
      ),
    );
  }

  Widget buildBody(BuildContext context) {
    var widget = StateBuilder<PreSearchController>(
      id: 100,
      builder: (logic) {
        if (comicSources.isEmpty) return buildEmpty(context);
        if (controller.text.removeAllBlank.isEmpty ||
            controller.text.endsWith(" ") ||
            searchController.suggestions.isEmpty) {
          return buildMainView(context, logic);
        } else {
          return buildSuggestions(context);
        }
      },
    );
    return Expanded(
      child: widget,
    );
  }

  Widget buildEmpty(BuildContext context) {
    var msg = "没有漫画源".tl;
    msg += '\n';
    msg += "请添加一些源".tl;
    return NetworkError(
      message: msg,
      retry: () async {
        await context.to(() => const ComicSourceSettings());
        if (!context.mounted) return;
        if (comicSources.isNotEmpty &&
            !comicSources.any((source) => source.key == searchController.target)) {
          final target = comicSources.first.key;
          appdata.appSettings.initialSearchTarget = target;
          appdata.updateSettings();
          searchController.updateTarget(target);
        } else {
          searchController.update();
        }
      },
      withAppbar: false,
      buttonText: "管理".tl,
    );
  }

  Widget buildMainView(BuildContext context, PreSearchController logic) {
    final showSideBar = MediaQuery.of(context).size.width > 950;
    var addWidth = (MediaQuery.of(context).size.width - 950) * 0.25;
    addWidth = addWidth.clamp(0, 50);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showSideBar)
          SizedBox(
            width: 250 + addWidth,
            height: double.infinity,
            child: buildHistorySideBar(),
          ),
        if (showSideBar)
          const VerticalDivider(
            width: 1,
          ),
        Expanded(
            child: CustomScrollView(
          slivers: [
            if (showSideBar)
              ListTile(
                leading: const Icon(Icons.select_all),
                title: Text("搜索选项".tl),
              ).toSliver(),
            buildTargetSelector(context).toSliver(),
            SliverAnimatedPaintExtent(
              duration: const Duration(milliseconds: 180),
              child: buildSearchOptions(context).toSliver(),
            ),
            if (!showSideBar) ...buildHistoryAndFavoritesForMobile(logic),
            SliverPadding(
              padding: EdgeInsets.only(bottom: context.padding.bottom),
            )
          ],
        )),
        if (showSideBar)
          const VerticalDivider(
            width: 1,
          ),
        if (showSideBar)
          SizedBox(
            width: 250 + addWidth,
            height: double.infinity,
            child: buildFavoriteSideBar(),
          ),
      ],
    );
  }

  Widget buildSuggestions(BuildContext context) {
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

    return StateBuilder<PreSearchController>(
      builder: (logic) {
        void onSelected(String text, TranslationType? type) {
          var words = controller.text.split(" ");
          if (words.length >= 2 &&
              check("${words[words.length - 2]} ${words[words.length - 1]}",
                  text, text.translateTagsToCN)) {
            controller.text = controller.text.replaceLast(
                "${words[words.length - 2]} ${words[words.length - 1]}", "");
          } else {
            controller.text =
                controller.text.replaceLast(words[words.length - 1], "");
          }
          if (text.contains(" ")) {
            if (logic.target == 'hitomi' &&
                ["male", "female", "language"].contains(type?.name)) {
              text = text.replaceAll(" ", '_');
              text = "${type?.name}:$text";
            } else {
              text = "\"$text\"";
            }
          }
          if (logic.target == 'ehentai') {
            if (type != null) {
              controller.text += "${type.name}:$text ";
            } else {
              controller.text += "$text ";
            }
          } else {
            controller.text += "$text ";
          }
          logic.update([1, 100]);
          _focusNode.requestFocus();
        }

        Widget widget;

        if (controller.text.removeAllBlank.isEmpty) {
          widget = buildMainView(context, logic);
        } else {
          bool showMethod = MediaQuery.of(context).size.width < 600;
          bool showTranslation = App.locale.languageCode == "zh";
          Widget buildItem(Pair<String, TranslationType> value) {
            if (value.left == "**URL**") {
              return ListTile(
                leading: const Icon(Icons.link),
                title: Text("打开链接".tl),
                subtitle: Text(
                  controller.text,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                ),
                trailing: const Icon(Icons.arrow_right),
                onTap: () {
                  handleAppLinks(Uri.parse(controller.text));
                },
              );
            }

            if (RegExp(r"^\*\*.*\*\*$").hasMatch(value.left)) {
              var key = value.left.substring(2, value.left.length - 2);
              var comicSource = ComicSource.find(key);
              if (comicSource == null) {
                return const SizedBox();
              }
              return ListTile(
                leading: const Icon(Icons.link),
                title: Text("${"打开漫画".tl}: ${comicSource.name}"),
                subtitle: Text(
                  controller.text,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                ),
                trailing: const Icon(Icons.arrow_right),
                onTap: () {
                  context.to(
                    () => ComicPage(
                      sourceKey: key,
                      id: controller.text,
                    ),
                  );
                },
              );
            }

            var subTitle = TagsTranslation.translationTagWithNamespace(
                value.left, value.right.name);
            return ListTile(
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(value.left),
                  if (!showMethod)
                    const SizedBox(
                      width: 12,
                    ),
                  if (!showMethod && showTranslation)
                    Text(
                      subTitle,
                      style: TextStyle(
                          fontSize: 14,
                          color: Theme.of(context).colorScheme.outline),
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

          widget = Column(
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
                        searchController.suggestions.clear();
                        logic.update([100]);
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
                  itemCount: searchController.suggestions.length,
                  itemBuilder: (context, index) =>
                      buildItem(searchController.suggestions[index]),
                ),
              )
            ],
          );
        }
        return widget;
      },
      id: 1,
    );
  }

  Widget buildTargetSelector(BuildContext context) {
    buildItem(PreSearchController logic, String id, String text) => Padding(
          padding: const EdgeInsets.all(4),
          child: FilterChipFixedWidth(
            label: Text(text),
            selected: logic.target == id || logic.aggregatedSearchMode != 0,
            onSelected: (b) {
              if (logic.aggregatedSearchMode != 0) return;
              logic.updateTarget(id);
            },
          ),
        );

    return StateBuilder<PreSearchController>(
      builder: (logic) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text("目标".tl)),
            Wrap(
              children: [
                for (var source in comicSources)
                  buildItem(logic, source.key, source.name.tl)
              ],
            ).paddingHorizontal(12),
            ListTile(
              title: Text("聚合搜索".tl),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  children: [
                    OptionChip(
                      text: "分开展示".tl,
                      isSelected: logic.aggregatedSearchMode == 1,
                      onTap: () {
                        logic.aggregatedSearchMode =
                            logic.aggregatedSearchMode == 1 ? 0 : 1;
                        logic.update();
                      },
                    ),
                    OptionChip(
                      text: "合并展示".tl,
                      isSelected: logic.aggregatedSearchMode == 2,
                      onTap: () {
                        logic.aggregatedSearchMode =
                            logic.aggregatedSearchMode == 2 ? 0 : 2;
                        logic.update();
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8)
          ],
        );
      },
    );
  }

  Widget buildSearchOptions(BuildContext context) {
    Widget buildLangSelector() {
      const languages = ["chinese", "japanese", "english"];
      return Padding(
        padding: const EdgeInsets.only(top: 8, left: 12, right: 12),
        child: Row(
          children: [
            const SizedBox(
              width: 8,
            ),
            Text("语言".tl),
            const SizedBox(
              width: 16,
            ),
            Select(
              initialValue: languages.indexOf(searchController.language ?? ""),
              onChange: (i) => searchController.language = languages[i],
              values: languages,
              outline: true,
            ),
          ],
        ),
      );
    }

    return StateBuilder<PreSearchController>(
      id: "mode",
      builder: (logic) {
        // 聚合搜索時隱藏搜索選項
         if (logic.aggregatedSearchMode != 0) {
          return const SizedBox();
        }

        var children = <Widget>[];
        if (logic.searchPageData.customOptionsBuilder != null) {
          children.add(
            logic.searchPageData.customOptionsBuilder!(context, [], (options) {
              logic.options = options;
            }),
          );
        } else {
          final searchOptions =
              logic.searchPageData.searchOptions ?? <SearchOptions>[];
          for (int i = 0; i < searchOptions.length; i++) {
            final option = searchOptions[i];
            if (logic.searchPageData.enableLanguageFilter &&
                appdata.settings[69] != "0" &&
                option.label == "语言") {
              continue;
            }
            children.add(ListTile(
              title: Text(option.label.tl),
            ));
            final isEh = logic.target == 'ehentai';
            if (isEh && option.type == 'dropdown') {
              children.add(Select(
                current: option.options[logic.options[i]]?.tl,
                values: option.options.values.map((e) => e.tl).toList(),
                onTap: (index) {
                  logic.options[i] = option.options.keys.elementAt(index);
                  logic.update();
                },
                minWidth: 96,
              ).paddingHorizontal(16));
              continue;
            }
            final multiSelect = isEh && option.type == 'multi-select';
            final selectedValues = <String>[];
            if (multiSelect) {
              final value = jsonDecode(logic.options[i]);
              selectedValues.addAll(value is List
                  ? value.map((e) => e.toString())
                  : [value.toString()]);
            }
            children.add(Wrap(
              runSpacing: 8,
              spacing: 8,
              children: option.options.entries.map<Widget>((e) {
                return OptionChip(
                  text: e.value.tl,
                  isSelected: multiSelect
                      ? selectedValues.contains(e.key)
                      : logic.options[i] == e.key,
                  onTap: () {
                    if (multiSelect) {
                      if (selectedValues.contains(e.key)) {
                        selectedValues.remove(e.key);
                      } else {
                        selectedValues.add(e.key);
                      }
                      logic.options[i] = jsonEncode(selectedValues);
                    } else {
                      logic.options[i] = e.key;
                    }
                    logic.update();
                  },
                );
              }).toList(),
            ).paddingHorizontal(16));
          }
        }
        if (logic.searchPageData.enableLanguageFilter) {
          children.add(buildLangSelector());
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ).paddingBottom(12);
      },
    );
  }

  Widget buildHistoryItem(String history, PreSearchController logic) {
    void deleteItem() {
      appdata.searchHistory.remove(history);
      appdata.writeSearchHistory();
      logic.update(["history"]);
    }

    return Flyout(
      enableLongPress: true,
      enableSecondaryTap: true,
      navigator: App.navigatorKey.currentState,
      flyoutBuilder: (context) {
        return FlyoutContent(
          title: "要删除此项目吗?".tl,
          actions: [
            FilledButton(
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.all(
                  Theme.of(context).colorScheme.error,
                ),
              ),
              onPressed: () {
                deleteItem();
                App.globalBack();
              },
              child: Text("确认".tl),
            )
          ],
        );
      },
      child: InkWell(
        onTap: () => search(history),
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 4, top: 2, bottom: 2),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      history,
                      style: const TextStyle(fontSize: 16),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  visualDensity: VisualDensity.compact,
                  tooltip: "删除".tl,
                  onPressed: deleteItem,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget buildFavoriteItem(String tag, PreSearchController logic) {
    return Flyout(
      enableLongPress: true,
      enableSecondaryTap: true,
      navigator: App.navigatorKey.currentState,
      flyoutBuilder: (context) {
        return FlyoutContent(
          title: "要删除此项目吗?".tl,
          actions: [
            FilledButton(
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.all(
                  Theme.of(context).colorScheme.error,
                ),
              ),
              onPressed: () {
                appdata.favoriteTags.remove(tag);
                appdata.writeFavoriteTags();
                logic.update();
              },
              child: Text("确认".tl),
            )
          ],
        );
      },
      child: ListTile(
        title: Text(tag),
        trailing: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () {
            appdata.favoriteTags.remove(tag);
            appdata.writeFavoriteTags();
            logic.update();
          },
        ),
        subtitle: Text(tag.split(':').first),
        onTap: () {
          String type = switch (tag.split(':').first) {
            "Picacg" => 'picacg',
            "EHentai" => 'ehentai',
            "JMComic" => 'jm',
            "hitomi" => 'hitomi',
            "HtComic" => 'htmanga',
            "Nhentai" => 'nhentai',
            _ => tag.split(':').first
          };
          final keyword = tag.substring(tag.indexOf(':') + 1);
          search(keyword, type);
        },
      ),
    );
  }

  Widget buildClearHistoryButton(PreSearchController logic) {
    return FlyoutIconButton(
      navigator: App.navigatorKey.currentState,
      flyoutBuilder: (context) {
        return FlyoutContent(
          title: "要清空历史记录吗?".tl,
          actions: [
            FilledButton(
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.all(
                  Theme.of(context).colorScheme.error,
                ),
              ),
              onPressed: () {
                appdata.searchHistory.clear();
                appdata.writeSearchHistory();
                logic.update(["history"]);
                App.globalBack();
              },
              child: Text("确认".tl),
            )
          ],
        );
      },
      icon: const Icon(Icons.delete_forever),
    );
  }

  Widget buildClearFavoriteButton(PreSearchController logic) {
    return FlyoutIconButton(
      navigator: App.navigatorKey.currentState,
      flyoutBuilder: (context) {
        return FlyoutContent(
          title: "要清空收藏吗?".tl,
          actions: [
            FilledButton(
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.all(
                  Theme.of(context).colorScheme.error,
                ),
              ),
              onPressed: () {
                appdata.favoriteTags.clear();
                appdata.writeFavoriteTags();
                logic.update();
                App.globalBack();
              },
              child: Text("确认".tl),
            )
          ],
        );
      },
      icon: const Icon(Icons.delete_forever),
    );
  }

  Widget buildHistorySideBar() {
    return StateBuilder<PreSearchController>(
      id: "history",
      builder: (logic) {
        return ListView.builder(
          padding: EdgeInsets.zero,
          itemCount: appdata.searchHistory.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return ListTile(
                leading: const Icon(Icons.history),
                title: Text("历史搜索".tl),
                trailing: buildClearHistoryButton(logic),
              );
            } else {
              var history =
                  appdata.searchHistory[appdata.searchHistory.length - index];
              return buildHistoryItem(history, logic);
            }
          },
        );
      },
    );
  }

  Widget buildFavoriteSideBar() {
    return StateBuilder<PreSearchController>(
      builder: (logic) => ListView.builder(
        padding: EdgeInsets.zero,
        itemCount: appdata.favoriteTags.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return ListTile(
              leading: const Icon(Icons.favorite_border),
              title: Text("收藏".tl),
              trailing: buildClearFavoriteButton(logic),
            );
          } else {
            final s = appdata.favoriteTags.elementAt(index - 1);
            return buildFavoriteItem(s, logic);
          }
        },
      ),
    );
  }

  Iterable<Widget> buildHistoryAndFavoritesForMobile(
      PreSearchController logic) sync* {
    yield const Divider().paddingHorizontal(16).toSliver();
    yield ListTile(
      leading: const Icon(Icons.history),
      title: Text("历史搜索".tl),
      trailing: buildClearHistoryButton(logic),
    ).toSliver();
    yield StateBuilder<PreSearchController>(
      id: "history",
      builder: (logic) {
        var length = appdata.searchHistory.length;
        if (length < 10) {
          logic.limitHistory = false;
        }
        if (logic.limitHistory) {
          length = length.clamp(0, 10);
        }
        return SliverList.builder(
          itemCount: length,
          itemBuilder: (context, index) {
            if (index == length - 1 && logic.limitHistory) {
              return TextButton(
                child: Text("查看更多".tl),
                onPressed: () {
                  logic.limitHistory = false;
                  logic.update(["history"]);
                },
              ).toAlign(Alignment.center);
            }
            var history =
                appdata.searchHistory[appdata.searchHistory.length - index - 1];
            return buildHistoryItem(history, logic);
          },
        );
      },
    );
    yield const Divider().paddingHorizontal(16).toSliver();
    yield ListTile(
      leading: const Icon(Icons.favorite_border),
      title: Text("收藏".tl),
      trailing: buildClearFavoriteButton(logic),
    ).toSliver();

    yield StateBuilder<PreSearchController>(
      builder: (logic) => SliverList.builder(
        itemCount: appdata.favoriteTags.length,
        itemBuilder: (context, index) {
          final s = appdata.favoriteTags.elementAt(index);
          return buildFavoriteItem(s, logic);
        },
      ),
    );
  }
}
