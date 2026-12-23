library comic_source;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:html/parser.dart' as html;
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/image_translation/translation_store.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/network/update.dart';
import 'package:pica_comic/utils/extensions.dart';
import '../../base.dart';
import '../../foundation/js_engine.dart';
import '../../network/base_comic.dart';
import '../../network/nhentai_network/nhentai_main_network.dart';
import '../../network/res.dart';
import '../../pages/hitomi/hitomi_home_page.dart';
import '../../pages/ehentai/accounts.dart';
import '../../pages/ehentai/eh_script_login_page.dart';
import '../../pages/script_login_page.dart';
import '../../pages/settings/pikacg_leavemsg_page.dart';
import '../../pages/settings/user_comments_page.dart';
import 'app_build_in_category.dart' show ehCategory;
import 'built_in/ehentai.dart';
import 'built_in/hitomi.dart';
import 'built_in/ht_manga.dart';
import 'built_in/jm.dart';
import 'built_in/nhentai.dart';
import 'built_in/picacg.dart';

part 'category.dart';

part 'favorites.dart';

part 'parser.dart';

/// build comic list, [Res.subData] should be maxPage or null if there is no limit.
typedef ComicListBuilder = Future<Res<List<BaseComic>>> Function(int page);

typedef LoginFunction = Future<Res<bool>> Function(String, String);

typedef LoadComicFunc = Future<Res<ComicInfoData>> Function(String id);

typedef LoadComicPagesFunc = Future<Res<List<String>>> Function(
    String id, String? ep);

typedef CommentsLoader = Future<Res<List<Comment>>> Function(
    String id, String? subId, int page, String? replyTo);

typedef SendCommentFunc = Future<Res<bool>> Function(
    String id, String? subId, String content, String? replyTo);

typedef ChapterCommentsLoader = Future<Res<List<Comment>>> Function(
    String comicId, String epId, int page, String? replyTo);

typedef SendChapterCommentFunc = Future<Res<bool>> Function(
    String comicId, String epId, String content, String? replyTo);

/// [isLiking] is true if the user is liking the comment, false if unliking.
/// return the new likes count or null.
typedef LikeCommentFunc = Future<Res<int?>> Function(
    String comicId, String? subId, String commentId, bool isLiking);

/// [isLiking] is true if the user is liking the comic, false if unliking.
typedef LikeComicFunc = Future<Res<void>> Function(
    String comicId, bool isLiking);

/// [isUp] is true if the user is upvoting the comment, false if downvoting.
/// return the new vote count or null.
typedef VoteCommentFunc = Future<Res<int?>> Function(
    String comicId, String? subId, String commentId, bool isUp, bool isCancel);

typedef GetImageLoadingConfigFunc = Future<Map<String, dynamic>> Function(
    String imageKey, String comicId, String epId)?;
typedef GetThumbnailLoadingConfigFunc = Future<Map<String, dynamic>> Function(
    String imageKey)?;

const copyMangaReLoginFailedMessage =
    'copy_manga: Login expired and re-login failed';

class ArchiveInfo {
  final String id;
  final String title;
  final String description;

  ArchiveInfo.fromJson(Map<String, dynamic> json)
      : id = json['id'] as String,
        title = json['title'] as String,
        description = json['description'] as String? ?? '';
}

class ArchiveDownloader {
  final Future<Res<List<ArchiveInfo>>> Function(String cid) getArchives;
  final Future<Res<String>> Function(String cid, String aid) getDownloadUrl;

  const ArchiveDownloader(this.getArchives, this.getDownloadUrl);
}

class ComicSource {
  static final builtIn = [picacg, ehentai, jm, hitomi, htManga, nhentai];

  static List<ComicSource> sources = [];

  /// Available updates for comic sources. key: source key, value: new version
  static Map<String, String> updates = {};

  static ComicSource? find(String key) =>
      sources.firstWhereOrNull((element) => element.key == key);

  static ComicSource? fromIntKey(int key) =>
      sources.firstWhereOrNull((element) => element.key.hashCode == key);

  static Future<void> init() async {
    for (var source in builtInSources) {
      if (appdata.appSettings.isComicSourceEnabled(source)) {
        try {
          var s = builtIn.firstWhere((e) => e.key == source);
          sources.add(s);
          await s.loadData();
          s.initData?.call(s);
        } catch (e, s) {
          log("Failed to init accounts data $source: $e\n$s", "ComicSource",
              LogLevel.error);
        }
      }
    }
    final path = "${App.dataPath}/comic_source";
    if (!(await Directory(path).exists())) {
      await Directory(path).create(recursive: true);
      return;
    }
    await for (var entity in Directory(path).list()) {
      if (entity is File && entity.path.endsWith(".js")) {
        try {
          final content = await entity.readAsString();
          if (content.trim().isEmpty) {
            log("Skipping empty comic source ${entity.path}",
                "ComicSource", LogLevel.warning);
            continue;
          }
          var source = await ComicSourceParser()
              .parse(content, entity.absolute.path);
          sources.add(source);
        } catch (e, s) {
          log("Failed to load comic source ${entity.path}\n$e\n$s",
              "ComicSource", LogLevel.error);
        }
      }
    }
  }

  static Future<void>? _reloadInFlight;

  static Future<void> reload() async {
    if (_reloadInFlight != null) {
      await _reloadInFlight;
      return;
    }
    final completer = Completer<void>();
    _reloadInFlight = completer.future;
    try {
      sources.clear();
      JsEngine().runCode("ComicSource.sources = {};");
      await init();
      completer.complete();
    } catch (e, s) {
      completer.completeError(e, s);
      rethrow;
    } finally {
      _reloadInFlight = null;
    }
  }

  /// Name of this source.
  final String name;

  /// Identifier of this source.
  final String key;

  int get intKey {
    return key.hashCode;
  }

  /// Account config.
  final AccountConfig? account;

  /// Category data used to build a static category tags page.
  final CategoryData? categoryData;

  /// Category comics data used to build a comics page with a category tag.
  final CategoryComicsData? categoryComicsData;

  /// Favorite data used to build favorite page.
  final FavoriteData? favoriteData;

  /// Explore pages.
  final List<ExplorePageData> explorePages;

  /// Search page.
  final SearchPageData? searchPageData;

  /// Settings.
  final List<SettingItem> settings;

  /// Venera format settings - stores raw settings from JS for loadSetting API
  final Map<String, dynamic> veneraSettings;

  /// Load comic info.
  final LoadComicFunc? loadComicInfo;

  /// Load comic pages.
  final LoadComicPagesFunc? loadComicPages;

  final ArchiveDownloader? archiveDownloader;

  final Future<Map<String, dynamic>> Function(
      String imageKey, String comicId, String epId)? getImageLoadingConfig;

  final Future<Map<String, dynamic>> Function(String imageKey)?
      getThumbnailLoadingConfig;

  final String? matchBriefIdReg;

  var data = <String, dynamic>{};

  bool get isLogin => data["account"] != null;

  final String filePath;

  final String url;

  final String version;

  final CommentsLoader? commentsLoader;

  final SendCommentFunc? sendCommentFunc;

  final ChapterCommentsLoader? chapterCommentsLoader;

  final SendChapterCommentFunc? sendChapterCommentFunc;

  final LikeCommentFunc? likeCommentFunc;

  final LikeComicFunc? likeComicFunc;

  final VoteCommentFunc? voteCommentFunc;

  final RegExp? idMatcher;

  final Widget Function(BuildContext context, String id, String? cover)?
      comicPageBuilder;

  Future<void> loadData() async {
    var file = File("${App.dataPath}/comic_source/$key.data");
    if (await file.exists()) {
      try {
        data = Map.from(jsonDecode(await file.readAsString()));
      } catch (e, s) {
        // 数据文件为空或损坏时，回退到空数据
        log("Failed to load data of $key: $e\n$s", "ComicSource",
            LogLevel.error);
        data = <String, dynamic>{};
      }
    }
  }

  /// 下载批次结束后调用，通知 JS 源重置其网页回退标记（若该源实现了
  /// `comic.resetWebFallback`）。
  Future<void> resetWebFallback() async {
    try {
      await JsEngine().runCode("""
        var s = ComicSource.sources.$key;
        if (s && s.comic && typeof s.comic.resetWebFallback === 'function') {
          s.comic.resetWebFallback();
        }
      """);
    } catch (_) {
      // 源未实现 resetWebFallback 或 JS 调用失败时静默忽略
    }
  }

  bool _isSaving = false;
  bool _haveWaitingTask = false;

  Future<void> saveData() async {
    if (_haveWaitingTask) return;
    while (_isSaving) {
      _haveWaitingTask = true;
      await Future.delayed(const Duration(milliseconds: 20));
      _haveWaitingTask = false;
    }
    _isSaving = true;
    try {
      var file = File("${App.dataPath}/comic_source/$key.data");
      if (!await file.exists()) {
        await file.create(recursive: true);
      }
      final tmp = File("${file.path}.tmp");
      await tmp.writeAsString(jsonEncode(data), flush: true);
      if (await file.exists()) {
        await file.delete();
      }
      await tmp.rename(file.path);
    } catch (e, s) {
      log("Failed to save data of $key: $e\n$s", "ComicSource", LogLevel.error);
    } finally {
      _isSaving = false;
    }
  }

  Future<bool> reLogin() async {
    final accountData = data["account"];
    if (accountData is! List ||
        accountData.length < 2 ||
        account?.login == null) {
      return false;
    }
    var res = await account!.login!(accountData[0], accountData[1]);
    if (res.error) {
      Log.error("Failed to re-login", res.errorMessage ?? "Error");
    }
    return !res.error;
  }

  // only for built-in comic sources
  final FutureOr<void> Function(ComicSource source)? initData;

  bool get isBuiltIn => filePath == 'built-in';

  final Widget Function(BuildContext, BaseComic, List<ComicTileMenuOption>?)?
      comicTileBuilderOverride;

  final bool enableTagsTranslate;

  ComicSource(
      this.name,
      this.key,
      this.account,
      this.categoryData,
      this.categoryComicsData,
      this.favoriteData,
      this.explorePages,
      this.searchPageData,
      this.settings,
      this.loadComicInfo,
      LoadComicPagesFunc? loadComicPages,
      this.getImageLoadingConfig,
      this.getThumbnailLoadingConfig,
      this.matchBriefIdReg,
      this.filePath,
      this.url,
      this.version,
      this.commentsLoader,
      this.sendCommentFunc,
      this.enableTagsTranslate,
      {this.veneraSettings = const {},
      this.archiveDownloader})
      : loadComicPages = _recordChapterPageCount(key, loadComicPages),
        initData = null,
        comicTileBuilderOverride = null,
        idMatcher = null,
        comicPageBuilder = null,
        chapterCommentsLoader = null,
        sendChapterCommentFunc = null,
        likeCommentFunc = null,
        likeComicFunc = null,
        voteCommentFunc = null;

  ComicSource.named({
    required this.name,
    required this.key,
    this.account,
    this.categoryData,
    this.categoryComicsData,
    this.favoriteData,
    this.explorePages = const [],
    this.searchPageData,
    this.settings = const [],
    this.loadComicInfo,
    LoadComicPagesFunc? loadComicPages,
    this.archiveDownloader,
    this.getImageLoadingConfig,
    this.getThumbnailLoadingConfig,
    this.matchBriefIdReg,
    required this.filePath,
    this.url = '',
    this.version = '',
    this.commentsLoader,
    this.sendCommentFunc,
    this.chapterCommentsLoader,
    this.sendChapterCommentFunc,
    this.likeCommentFunc,
    this.likeComicFunc,
    this.voteCommentFunc,
    this.initData,
    this.comicTileBuilderOverride,
    this.idMatcher,
    this.comicPageBuilder,
    this.enableTagsTranslate = true,
    this.veneraSettings = const {},
  }) : loadComicPages = _recordChapterPageCount(key, loadComicPages);

  ComicSource.unknown(this.key)
      : name = "Unknown",
        account = null,
        categoryData = null,
        categoryComicsData = null,
        favoriteData = null,
        explorePages = [],
        searchPageData = null,
        settings = [],
        veneraSettings = const {},
        loadComicInfo = null,
        loadComicPages = null,
        archiveDownloader = null,
        getImageLoadingConfig = null,
        getThumbnailLoadingConfig = null,
        matchBriefIdReg = null,
        filePath = "",
        url = "",
        version = "",
        commentsLoader = null,
        sendCommentFunc = null,
        chapterCommentsLoader = null,
        sendChapterCommentFunc = null,
        likeCommentFunc = null,
        likeComicFunc = null,
        voteCommentFunc = null,
        initData = null,
        comicTileBuilderOverride = null,
        idMatcher = null,
        comicPageBuilder = null,
        enableTagsTranslate = false;
}

LoadComicPagesFunc? _recordChapterPageCount(
  String sourceKey,
  LoadComicPagesFunc? loader,
) {
  if (loader == null) return null;
  return (comicId, chapterId) async {
    final result = await loader(comicId, chapterId);
    if (!result.error) {
      TranslationStore().recordChapterPageCount(
        sourceKey,
        comicId,
        chapterId ?? '0',
        result.data.length,
      );
    }
    return result;
  };
}

class AccountConfig {
  final LoginFunction? login;

  final FutureOr<void> Function(BuildContext)? onLogin;

  final String? loginWebsite;

  final String? registerWebsite;

  final void Function() logout;

  final bool allowReLogin;

  final List<AccountInfoItem> infoItems;

  const AccountConfig(
      this.login, this.loginWebsite, this.registerWebsite, this.logout,
      {this.onLogin})
      : allowReLogin = true,
        infoItems = const [];

  const AccountConfig.named({
    this.login,
    this.loginWebsite,
    this.registerWebsite,
    required this.logout,
    this.onLogin,
    this.allowReLogin = true,
    this.infoItems = const [],
  });
}

class AccountInfoItem {
  final String title;
  final String Function()? data;
  final void Function()? onTap;
  final WidgetBuilder? builder;

  AccountInfoItem({required this.title, this.data, this.onTap, this.builder});
}

class LoadImageRequest {
  String url;

  Map<String, String> headers;

  LoadImageRequest(this.url, this.headers);
}

class ExplorePageData {
  final String title;

  final ExplorePageType type;

  final ComicListBuilder? loadPage;

  final Future<Res<List<ExplorePagePart>>> Function()? loadMultiPart;

  /// return a `List` contains `List<BaseComic>` or `ExplorePagePart`
  final Future<Res<List<Object>>> Function(int index)? loadMixed;

  final WidgetBuilder? overridePageBuilder;

  ExplorePageData(this.title, this.type, this.loadPage, this.loadMultiPart)
      : loadMixed = null,
        overridePageBuilder = null;

  ExplorePageData.named({
    required this.title,
    required this.type,
    this.loadPage,
    this.loadMultiPart,
    this.loadMixed,
    this.overridePageBuilder,
  });
}

class ExplorePagePart {
  final String title;

  final List<BaseComic> comics;

  /// If this is not null, the [ExplorePagePart] will show a button to jump to new page.
  ///
  /// Value of this field should match the following format:
  ///   - search:keyword
  ///   - category:categoryName
  ///
  /// End with `@`+`param` if the category has a parameter.
  final String? viewMore;

  const ExplorePagePart(this.title, this.comics, this.viewMore);
}

enum ExplorePageType {
  multiPageComicList,
  singlePageWithMultiPart,
  mixed,
  override,
}

typedef SearchFunction = Future<Res<List<BaseComic>>> Function(
    String keyword, int page, List<String> searchOption);

class SearchPageData {
  /// If this is not null, the default value of search options will be first element.
  final List<SearchOptions>? searchOptions;

  final Widget Function(BuildContext, List<String> initialValues,
      void Function(List<String>))? customOptionsBuilder;

  final Widget Function(String keyword, List<String> options)?
      overrideSearchResultBuilder;

  final SearchFunction? loadPage;

  final bool enableLanguageFilter;

  final bool enableTagsSuggestions;

  const SearchPageData(this.searchOptions, this.loadPage)
      : enableLanguageFilter = false,
        customOptionsBuilder = null,
        overrideSearchResultBuilder = null,
        enableTagsSuggestions = false;

  const SearchPageData.named({
    this.searchOptions,
    this.loadPage,
    this.enableLanguageFilter = false,
    this.customOptionsBuilder,
    this.overrideSearchResultBuilder,
    this.enableTagsSuggestions = false,
  });
}

class SearchOptions {
  final LinkedHashMap<String, String> options;

  final String label;
  final String type;
  final String? _defaultValue;

  const SearchOptions(this.options, this.label,
      {this.type = 'select', String? defaultValue})
      : _defaultValue = defaultValue;

  String get defaultValue => _defaultValue ?? options.keys.first;

  const SearchOptions.named({
    required this.options,
    required this.label,
    this.type = 'select',
    String? defaultValue,
  }) : _defaultValue = defaultValue;
}

class SettingItem {
  final String name;
  final String iconName;
  final SettingType type;
  final List<String>? options;

  const SettingItem(this.name, this.iconName, this.type, this.options);
}

enum SettingType {
  switcher,
  selector,
  input,
}

class ComicChapters {
  final Map<String, String>? _chapters;

  final Map<String, Map<String, String>>? _groupedChapters;

  const ComicChapters(Map<String, String> this._chapters)
      : _groupedChapters = null;

  const ComicChapters.grouped(
      Map<String, Map<String, String>> this._groupedChapters)
      : _chapters = null;

  factory ComicChapters.fromJson(dynamic json) {
    if (json is! Map) return ComicChapters(const {});
    var chapters = <String, String>{};
    var groupedChapters = <String, Map<String, String>>{};
    for (var entry in json.entries) {
      var key = entry.key?.toString() ?? '';
      if (key.isEmpty) continue;
      var value = entry.value;
      if (value is Map) {
        var innerMap = <String, String>{};
        for (var innerEntry in value.entries) {
          var innerKey = innerEntry.key?.toString() ?? '';
          if (innerKey.isNotEmpty) {
            innerMap[innerKey] = innerEntry.value?.toString() ?? '';
          }
        }
        if (innerMap.isNotEmpty) {
          groupedChapters[key] = innerMap;
        }
      } else if (value != null) {
        chapters[key] = value.toString();
      }
    }
    if (groupedChapters.isNotEmpty) {
      return ComicChapters.grouped(groupedChapters);
    } else if (chapters.isNotEmpty) {
      return ComicChapters(chapters);
    } else {
      return ComicChapters(const {});
    }
  }

  static ComicChapters? fromJsonOrNull(dynamic json) {
    if (json == null) return null;
    final parsed = ComicChapters.fromJson(json);
    return parsed.length == 0 ? null : parsed;
  }

  Map<String, dynamic> toJson() {
    if (_chapters != null) {
      return _chapters;
    } else {
      return _groupedChapters!;
    }
  }

  bool get isGrouped => _groupedChapters != null;

  Iterable<String> get groups => _groupedChapters?.keys ?? [];

  Map<String, String> get allChapters {
    if (_chapters != null) return _chapters!;
    var res = <String, String>{};
    for (var entry in _groupedChapters!.values) {
      res.addAll(entry);
    }
    return res;
  }

  Map<String, String> getGroup(String group) {
    return _groupedChapters![group] ?? {};
  }

  Map<String, String> getGroupByIndex(int index) {
    return _groupedChapters!.values.elementAt(index);
  }

  int get length {
    return isGrouped
        ? _groupedChapters!.values.map((e) => e.length).fold(0, (a, b) => a + b)
        : _chapters!.length;
  }

  int get groupCount => _groupedChapters?.length ?? 0;

  Iterable<String> get ids sync* {
    if (isGrouped) {
      for (var entry in _groupedChapters!.values) {
        yield* entry.keys;
      }
    } else {
      yield* _chapters!.keys;
    }
  }

  Iterable<String> get titles sync* {
    if (isGrouped) {
      for (var entry in _groupedChapters!.values) {
        yield* entry.values;
      }
    } else {
      yield* _chapters!.values;
    }
  }

  String? operator [](String key) {
    if (isGrouped) {
      for (var entry in _groupedChapters!.values) {
        if (entry.containsKey(key)) return entry[key];
      }
      return null;
    } else {
      return _chapters![key];
    }
  }
}

/// JS 源返回的上传者信息, 用于渲染漫画详情页的上传者卡片
class UploaderInfo {
  final String id;
  final String name;
  final String? avatarUrl;
  final String? frameUrl;
  final String? slogan;
  final int level;
  final String? updateTime;

  const UploaderInfo(this.id, this.name,
      {this.avatarUrl,
      this.frameUrl,
      this.slogan,
      this.level = 0,
      this.updateTime});

  UploaderInfo.fromJson(Map<String, dynamic> json)
      : id = json["id"]?.toString() ?? "",
        name = json["name"]?.toString() ?? "",
        avatarUrl = json["avatarUrl"]?.toString(),
        frameUrl = json["frameUrl"]?.toString(),
        slogan = json["slogan"]?.toString(),
        level = json["level"] is num
            ? (json["level"] as num).toInt()
            : int.tryParse(json["level"]?.toString() ?? "") ?? 0,
        updateTime = json["updateTime"]?.toString();

  Map<String, dynamic> toJson() => {
        "id": id,
        "name": name,
        "avatarUrl": avatarUrl,
        "frameUrl": frameUrl,
        "slogan": slogan,
        "level": level,
        "updateTime": updateTime,
      };
}

class ComicInfoData with HistoryMixin {
  @override
  final String title;

  @override
  final String? subTitle;

  @override
  final String cover;

  final String? description;

  final Map<String, List<String>> tags;

  /// id-name
  final ComicChapters? chapters;

  final List<String>? thumbnails;

  final Future<Res<List<String>>> Function(String id, int page)?
      thumbnailLoader;

  final int thumbnailMaxPage;

  final List<BaseComic>? suggestions;

  final String sourceKey;

  final String comicId;

  final bool? isFavorite;

  final String? subId;

  final double? stars;

  /// uploader info card data (JS sources)
  final UploaderInfo? uploader;

  final int? pages;

  /// likes count of the comic (JS sources)
  int? likesCount;

  /// whether current user liked the comic (JS sources)
  bool? isLiked;

  /// comments count of the comic (JS sources)
  int? commentsCount;

  /// url of the comic page on the source website (JS sources)
  final String? url;

  ComicInfoData(
      this.title,
      this.subTitle,
      this.cover,
      this.description,
      this.tags,
      this.chapters,
      this.thumbnails,
      this.thumbnailLoader,
      this.thumbnailMaxPage,
      this.suggestions,
      this.sourceKey,
      this.comicId,
      {this.isFavorite,
      this.subId,
      this.stars,
      this.uploader,
      this.pages,
      this.likesCount,
      this.isLiked,
      this.commentsCount,
      this.url});

  Map<String, dynamic> toJson() {
    return {
      "title": title,
      "subTitle": subTitle,
      "cover": cover,
      "description": description,
      "tags": tags,
      "chapters": chapters?.toJson(),
      "sourceKey": sourceKey,
      "comicId": comicId,
      "isFavorite": isFavorite,
      "subId": subId,
      "stars": stars,
      "uploader": uploader?.toJson(),
      "pages": pages,
      "likesCount": likesCount,
      "isLiked": isLiked,
      "commentsCount": commentsCount,
      "url": url,
    };
  }

  static Map<String, List<String>> _generateMap(Map<String, dynamic> map) {
    var res = <String, List<String>>{};
    map.forEach((key, value) {
      res[key] = List<String>.from(value);
    });
    return res;
  }

  ComicInfoData.fromJson(Map<String, dynamic> json)
      : title = json["title"],
        subTitle = json["subTitle"],
        cover = json["cover"],
        description = json["description"],
        tags = _generateMap(json["tags"]),
        chapters = ComicChapters.fromJsonOrNull(json["chapters"]),
        sourceKey = json["sourceKey"],
        comicId = json["comicId"],
        thumbnails = null,
        thumbnailLoader = null,
        thumbnailMaxPage = 0,
        suggestions = null,
        isFavorite = json["isFavorite"],
        subId = json["subId"],
        stars =
            json["stars"] != null ? (json["stars"] as num).toDouble() : null,
        pages = switch (json["pages"] ?? json["maxPage"]) {
          num value when value.isFinite => value.toInt(),
          String value => int.tryParse(value),
          _ => null,
        },
        uploader = json["uploader"] is Map
            ? UploaderInfo.fromJson(Map<String, dynamic>.from(json["uploader"]))
            : null,
        likesCount = switch (json["likesCount"]) {
          num value when value.isFinite => value.toInt(),
          String value => int.tryParse(value),
          _ => null,
        },
        isLiked = json["isLiked"] is bool ? json["isLiked"] : null,
        commentsCount = switch (json["commentsCount"]) {
          num value when value.isFinite => value.toInt(),
          String value => int.tryParse(value),
          _ => null,
        },
        url = json["url"] is String ? json["url"] : null;

  @override
  HistoryType get historyType => HistoryType(sourceKey.hashCode);

  @override
  String get target => comicId;

  String? findUpdateTime() {
    const acceptedNamespaces = [
      "更新",
      "最後更新",
      "最后更新",
      "update",
      "last update",
    ];
    for (var entry in tags.entries) {
      if (acceptedNamespaces.contains(entry.key.toLowerCase()) &&
          entry.value.isNotEmpty) {
        var value = entry.value.first;
        var parts = value.split(RegExp(r'[-/年月日]'));
        if (parts.length >= 3) {
          try {
            var year = int.parse(parts[0]);
            var month = int.parse(parts[1]);
            var day = int.parse(parts[2].split(RegExp(r'[^\d]')).first);
            if (year < 2000 || year > 3000) return null;
            if (month < 1 || month > 12) return null;
            if (day < 1 || day > 31) return null;
            return "$year-$month-$day";
          } catch (_) {
            continue;
          }
        }
      }
    }
    return null;
  }
}

typedef CategoryComicsLoader = Future<Res<List<BaseComic>>> Function(
    String category, String? param, List<String> options, int page);

typedef CategoryOptionsLoader = Future<Res<List<CategoryComicsOptions>>>
    Function(String category, String? param);

class CategoryComicsData {
  /// options
  final List<CategoryComicsOptions> options;

  /// [category] is the one clicked by the user on the category page.

  /// if [BaseCategoryPart.categoryParams] is not null, [param] will be not null.
  ///
  /// [Res.subData] should be maxPage or null if there is no limit.
  final CategoryComicsLoader load;

  final RankingData? rankingData;

  final CategoryOptionsLoader? optionsLoader;

  const CategoryComicsData(this.options, this.load,
      {this.rankingData, this.optionsLoader});

  const CategoryComicsData.named({
    this.options = const [],
    required this.load,
    this.rankingData,
    this.optionsLoader,
  });
}

class RankingData {
  final Map<String, String> options;

  final Future<Res<List<BaseComic>>> Function(String option, int page) load;

  const RankingData(this.options, this.load);

  const RankingData.named({
    required this.options,
    required this.load,
  });
}

class CategoryComicsOptions {
  final String label;

  /// Use a [LinkedHashMap] to describe an option list.
  /// key is for loading comics, value is the name displayed on screen.
  /// Default value will be the first of the Map.
  final LinkedHashMap<String, String> options;

  /// If [notShowWhen] contains category's name, the option will not be shown.
  final List<String> notShowWhen;

  final List<String>? showWhen;

  const CategoryComicsOptions(this.options, this.notShowWhen, this.showWhen,
      {this.label = ""});

  const CategoryComicsOptions.named({
    required this.options,
    this.notShowWhen = const [],
    this.showWhen,
    this.label = "",
  });
}

class Comment {
  final String userName;
  final String? avatar;
  final String content;
  final String? time;
  final int? replyCount;
  final String? id;
  int? score;
  final bool? isLiked;
  int? voteStatus;

  Comment(this.userName, this.avatar, this.content, this.time, this.replyCount,
      this.id,
      {this.score, this.isLiked, this.voteStatus});

  Map<String, dynamic> toJson() => {
        "userName": userName,
        "avatar": avatar,
        "content": content,
        "time": time,
        "replyCount": replyCount,
        "id": id,
        "score": score,
        "isLiked": isLiked,
        "voteStatus": voteStatus,
      };

  factory Comment.fromJson(Map<String, dynamic> json) => Comment(
        json["userName"] ?? "",
        json["avatar"],
        json["content"] ?? "",
        json["time"],
        json["replyCount"],
        json["id"],
        score: json["score"],
        isLiked: json["isLiked"],
        voteStatus: json["voteStatus"],
      );
}
