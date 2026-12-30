part of comic_source;

class ComicSourceParseException implements Exception {
  final String message;

  ComicSourceParseException(this.message);

  @override
  String toString() {
    return message;
  }
}

class ComicSourceParser {
  /// comic source key
  String? _key;

  String? _name;

  ArchiveDownloader? _parseArchiveDownloader() {
    final key = _key!;
    if (JsEngine().runCode("""
      typeof ComicSource.sources.$key.comic?.archive?.getArchives === 'function' &&
      typeof ComicSource.sources.$key.comic?.archive?.getDownloadUrl === 'function'
    """) != true) {
      return null;
    }
    return ArchiveDownloader(
      (cid) async {
        try {
          final result = await JsEngine().runCode(
              'ComicSource.sources.$key.comic.archive.getArchives(${jsonEncode(cid)})');
          return Res((result as List)
              .map((e) => ArchiveInfo.fromJson(Map<String, dynamic>.from(e)))
              .toList());
        } catch (e, s) {
          log('$e\n$s', 'Network', LogLevel.error);
          return Res.error(e.toString());
        }
      },
      (cid, aid) async {
        try {
          final result = await JsEngine().runCode(
              'ComicSource.sources.$key.comic.archive.getDownloadUrl('
              '${jsonEncode(cid)}, ${jsonEncode(aid)})');
          return Res(result as String);
        } catch (e, s) {
          log('$e\n$s', 'Network', LogLevel.error);
          return Res.error(e.toString());
        }
      },
    );
  }

  Future<ComicSource> createAndParse(String js, String fileName) async {
    var sanitized = fileName.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
    if (!sanitized.endsWith(".js")) {
      sanitized = "$sanitized.js";
    }
    final stem = sanitized.substring(0, sanitized.length - 3);
    var file = File("${App.dataPath}/comic_source/$sanitized");
    if (file.existsSync()) {
      int i = 0;
      while (file.existsSync()) {
        file = File("${App.dataPath}/comic_source/$stem($i).js");
        i++;
      }
    }
    await file.writeAsString(js);
    try {
      return await parse(js, file.path);
    } catch (e) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }

  Future<ComicSource> parse(String js, String filePath) async {
    js = js.replaceAll("\r\n", "\n");
    var line1 = js.split('\n').firstWhereOrNull((element) =>
        element.trim().startsWith("class ") &&
        element.contains("extends ComicSource"));
    if (line1 == null) {
      throw ComicSourceParseException("Invalid Content");
    }
    var className =
        line1.trim().split("class")[1].split("extends ComicSource").first;
    className = className.trim();
    JsEngine().runCode("""
      (() => {
        $js
        this['temp'] = new $className()
      }).call()
    """);
    _name = JsEngine().runCode("this['temp'].name")
        ?? (throw ComicSourceParseException('name is required'));
    var rawKey = JsEngine().runCode("this['temp'].key");
    if (rawKey is! String || rawKey.isEmpty) {
      throw ComicSourceParseException('key is required');
    }
    final key = rawKey;
    var version = JsEngine().runCode("this['temp'].version")
        ?? (throw ComicSourceParseException('version is required'));
    var minAppVersion = JsEngine().runCode("this['temp'].minAppVersion");
    var url = JsEngine().runCode("this['temp'].url");
    var matchBriefIdRegex =
        JsEngine().runCode("this['temp'].comic?.matchBriefIdRegex");
    var idMatcherStr = JsEngine().runCode("this['temp'].idMatcher") ??
        JsEngine().runCode("this['temp'].comic?.idMatcher");
    RegExp? idMatcher;
    if (idMatcherStr is String && idMatcherStr.isNotEmpty) {
      try {
        idMatcher = RegExp(idMatcherStr);
      } catch (_) {}
    }
    // Check for enableTagsTranslate at root level or in comic config (Venera compatibility)
    var enableTagsTranslate = JsEngine().runCode("this['temp'].enableTagsTranslate") ??
                              JsEngine().runCode("this['temp'].comic?.enableTagsTranslate") ??
                              false;
    if (minAppVersion != null) {
      if (compareSemVer(minAppVersion, appVersion.split('-').first)) {
        throw ComicSourceParseException("minAppVersion $minAppVersion is required");
      }
    }
    _key = key;
    _checkKeyValidation();
    // Remove existing source with same key only after validation succeeds
    ComicSource.sources.removeWhere((source) => source.key == key);

    JsEngine().runCode("""
      ComicSource.sources.$_key = this['temp'];
    """);

    final account = _loadAccountConfig();
    final explorePageData = _loadExploreData();
    final categoryPageData = _loadCategoryData();
    final categoryComicsData =
    _loadCategoryComicsData();
    final searchData = _loadSearchData();
    final loadComicFunc = _parseLoadComicFunc();
    final loadComicPagesFunc = _parseLoadComicPagesFunc();
    final getImageLoadingConfigFunc = _parseImageLoadingConfigFunc();
    final getThumbnailLoadingConfigFunc = _parseThumbnailLoadingConfigFunc();
    final favoriteData = _loadFavoriteData();
    final commentsLoader = _parseCommentsLoader();
    final sendCommentFunc = _parseSendCommentFunc();
    final chapterCommentsLoader = _parseChapterCommentsLoader();
    final sendChapterCommentFunc = _parseSendChapterCommentFunc();
    final veneraSettings = _parseVeneraSettings();

    var source = ComicSource.named(
        name: _name!,
        key: key,
        account: account,
        categoryData: categoryPageData,
        categoryComicsData: categoryComicsData,
        favoriteData: favoriteData,
        explorePages: explorePageData,
        searchPageData: searchData,
        settings: [],
        loadComicInfo: loadComicFunc,
        loadComicPages: loadComicPagesFunc,
        archiveDownloader: _parseArchiveDownloader(),
        getImageLoadingConfig: getImageLoadingConfigFunc,
        getThumbnailLoadingConfig: getThumbnailLoadingConfigFunc,
        matchBriefIdReg: matchBriefIdRegex,
        filePath: filePath,
        url: url ?? "",
        version: version ?? "1.0.0",
        commentsLoader: commentsLoader,
        sendCommentFunc: sendCommentFunc,
        chapterCommentsLoader: chapterCommentsLoader,
        sendChapterCommentFunc: sendChapterCommentFunc,
        likeCommentFunc: _parseLikeCommentFunc(),
        likeComicFunc: _parseLikeComicFunc(),
        voteCommentFunc: _parseVoteCommentFunc(),
        enableTagsTranslate: enableTagsTranslate,
        veneraSettings: veneraSettings,
        idMatcher: idMatcher);

    await source.loadData();

    // 当 JS 源覆盖同 key 的内置源时, 让内置源对象直接共享 JS 源的数据 map。
    // 这样读取内置源数据的代码 (如 PicacgNetwork 读取 picacg.data)
    // 与 JS 源的 saveData/loadData 操作的是同一份数据, 始终保持同步。
    var builtInSource = ComicSource.builtIn.firstWhereOrNull((e) => e.key == key);
    if (builtInSource != null && !identical(builtInSource, source)) {
      builtInSource.data.forEach((k, v) {
        source.data.putIfAbsent(k, () => v);
      });
      builtInSource.data = source.data;
    }

    final initKey = _key!;
    Future.delayed(const Duration(milliseconds: 50), () {
      try {
        if (initKey == 'jm') {
          // Override JM domains and check-in so online JS source shares the
          // unified Dart-side API domain list, Web domain selector, and dailyChk
          // instead of hitting upstream BytePlus TOS or stale JS handlers.
          JsEngine().runCode(r"""
            (function() {
              var temp = ComicSource.sources.jm;
              if (!temp) return;
              var domains = sendMessage({ method: 'jm_ui', key: 'jm', function: 'getDomains' });
              if (!Array.isArray(domains) || domains.length === 0) {
                domains = ['www.cdnhth.club', 'www.cdngwc.cc', 'www.cdngwc.net', 'www.cdngwc.club'];
              }
              if (typeof temp.constructor !== 'undefined') {
                temp.constructor.fallbackServers = domains;
                temp.constructor.apiDomains = domains;
              }
              Object.defineProperty(temp, 'baseUrl', {
                configurable: true,
                get: function() {
                  var host = sendMessage({ method: 'jm_ui', key: 'jm', function: 'getCurrentDomain' });
                  if (typeof host === 'string' && host.length > 0) {
                    return 'https://' + host.replace(/^https?:\/\//, '').replace(/\/+$/, '');
                  }
                  return 'https://www.cdnhth.club';
                }
              });
              temp.refreshApiDomains = async function(showConfirmDialog) {
                if (showConfirmDialog) {
                  await sendMessage({ method: 'jm_ui', key: 'jm', function: 'openDomainSelector' });
                }
              };
              temp.dailyCheckIn = async function(isTask) {
                await sendMessage({ method: 'jm_ui', key: 'jm', function: 'dailyCheckIn', isTask: !!isTask });
              };
            })()
          """);
        }
        JsEngine().runCode("if (ComicSource.sources.$initKey && typeof ComicSource.sources.$initKey.init === 'function') ComicSource.sources.$initKey.init()");
      } catch (e, s) {
        log("Failed to init JS source $initKey: $e\n$s", "ComicSource",
            LogLevel.error);
      }
    });

    return source;
  }

  _checkKeyValidation() {
    // 仅允许数字和字母以及下划线
    if (!_key!.contains(RegExp(r"^[a-zA-Z0-9_]+$"))) {
      throw ComicSourceParseException("key $_key is invalid");
    }
  }

  bool _checkExists(String index){
    return JsEngine().runCode("ComicSource.sources.$_key.$index !== null "
        "&& ComicSource.sources.$_key.$index !== undefined");
  }

  dynamic _getValue(String index) {
    return JsEngine().runCode("ComicSource.sources.$_key.$index");
  }

  AccountConfig? _loadAccountConfig() {
    if (!_checkExists("account")) {
      return null;
    }
    if (_getValue("account.type") == "script") {
      final key = _key!;
      return AccountConfig.named(
        onLogin: (context) async {
          final success = await App.to<bool>(context, () => ScriptLoginPage(
            call: (method, arguments) async => await JsEngine().runCode(
              "ComicSource.sources[${jsonEncode(key)}].account[${jsonEncode(method)}]"
              "(${arguments.map(jsonEncode).join(',')})",
            ),
          ));
          if (success != true) return;
          final source = ComicSource.find(key)!;
          source.data["account"] = 'ok';
          await source.saveData();
          // Legacy native pages share the script source's login state.
          if (key == 'nhentai') {
            NhentaiNetwork().logged = true;
            final userAgent = source.data['_loginUserAgent'];
            if (userAgent is String && userAgent.isNotEmpty) {
              appdata.implicitData[3] = userAgent;
              appdata.writeImplicitData();
            }
          }
        },
        logout: () {
          JsEngine().runCode("ComicSource.sources[${jsonEncode(key)}].account.logout()");
          if (key == 'nhentai') NhentaiNetwork().logged = false;
        },
        allowReLogin: false,
      );
    }
    if (_key == "nhentai" && _getValue("account.native") == "nhentai") {
      // Reuse login.dart, including CAPTCHA, cookies and native logout.
      return nhentai.account;
    }
    if (_key == "ehentai" &&
        _checkExists("account.loginWithCookies") &&
        _checkExists("account.loginWithCookies.validate")) {
      final key = _key!;
      final hasWebview = _checkExists("account.loginWithWebview");
      return AccountConfig.named(
        onLogin: (context) async {
          final success = await App.to<bool>(context, () => EhScriptLoginPage(
            fields: List<String>.from(
                _getValue("account.loginWithCookies.fields")),
            validateCookies: (values) async => await JsEngine().runCode(
              "ComicSource.sources.$key.account.loginWithCookies.validate"
              "(${jsonEncode(values)})",
            ) == true,
            loginUrl: hasWebview
                ? _getValue("account.loginWithWebview.url") as String?
                : null,
            checkStatus: hasWebview
                ? (url, title) async => await JsEngine().runCode(
                    "ComicSource.sources.$key.account.loginWithWebview.checkStatus"
                    "(${jsonEncode(url)}, ${jsonEncode(title)})",
                  ) == true
                : null,
            onLoginSuccess: hasWebview &&
                    _checkExists("account.loginWithWebview.onLoginSuccess")
                ? () async {
                    await JsEngine().runCode(
                        "ComicSource.sources.$key.account.loginWithWebview.onLoginSuccess()");
                  }
                : null,
          ));
          if (success != true) return;
          final source = ComicSource.find(key)!;
          source.data["account"] = 'ok';
          await source.saveData();
        },
        logout: () {
          JsEngine().runCode("ComicSource.sources.$key.account.logout()");
        },
        infoItems: _parseAccountInfoItems(),
        allowReLogin: false,
      );
    }

    Future<Res<bool>> login(account, pwd) async {
      try {
        await JsEngine().runCode("""
          ComicSource.sources.$_key.account.login(${jsonEncode(account)}, 
          ${jsonEncode(pwd)})
        """);
        var source = ComicSource.sources
            .firstWhere((element) => element.key == _key);
        source.data["account"] = <String>[account, pwd];
        source.saveData();
        return const Res(true);
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    }

    void logout(){
      JsEngine().runCode("ComicSource.sources.$_key.account.logout()");
    }

    var infoItems = _parseAccountInfoItems();

    return AccountConfig.named(
      login: login,
      loginWebsite: _checkExists("account.login")
          ? _getValue("account.login.website")
          : null,
      registerWebsite: _getValue("account.registerWebsite"),
      logout: logout,
      infoItems: infoItems,
    );
  }

  /// Parse the "account.infoItems" field of a JS comic source.
  List<AccountInfoItem> _parseAccountInfoItems() {
    var infoItems = <AccountInfoItem>[];
    try {
      var items = _getValue("account.infoItems");
      if (items is List) {
        for (int i = 0; i < items.length; i++) {
          var item = items[i];
          if (item is! Map) continue;
          var title = item["title"]?.toString() ?? "";
          if (title.isEmpty) continue;
          infoItems.add(AccountInfoItem(
            title: title,
            data: item["data"] != null
                ? () {
                    try {
                      var res = JsEngine().runCode(
                          "ComicSource.sources.$_key.account.infoItems[$i].data()");
                      return res?.toString() ?? "";
                    } catch (e) {
                      return "";
                    }
                  }
                : null,
            onTap: _parseAccountInfoAction(item["action"]?.toString()),
          ));
        }
      }
    } catch (e) {
      log("Failed to parse account infoItems: $e", "Network", LogLevel.error);
    }
    return infoItems;
  }

  /// Parse the action of a JS account info item to an onTap callback.
  /// Supported actions: "picacg_leave_messages", "picacg_user_comments",
  /// "ehentai_cookie_management".
  void Function()? _parseAccountInfoAction(String? action) {
    if (action == null) {
      return null;
    }
    return () {
      switch (action) {
        case "picacg_leave_messages":
          App.mainNavigatorKey?.currentContext
              ?.to(() => const PicacgLeaveMsgPage());
          App.globalBack();
        case "picacg_user_comments":
          App.mainNavigatorKey?.currentContext
              ?.to(() => const UserCommentsPage());
          App.globalBack();
        case "ehentai_cookie_management":
          App.mainNavigatorKey?.currentContext
              ?.to(() => const CookieManagementPage());
          App.globalBack();
      }
    };
  }

  String? _parseExploreViewMore(dynamic value) {
    if (value is String) return value.isEmpty ? null : value;
    if (value is! Map || value["attributes"] is! Map) return null;
    final attributes = value["attributes"] as Map;
    if (value["page"] == "search") {
      final keyword = attributes["keyword"] ?? attributes["text"];
      return keyword is String ? "search:$keyword" : null;
    }
    if (value["page"] == "category") {
      final category = attributes["category"];
      if (category is! String) return null;
      final param = attributes["param"];
      return param == null ? "category:$category" : "category:$category@$param";
    }
    return null;
  }

  List<ExplorePageData> _loadExploreData() {
    if (!_checkExists("explore")) {
      return const [];
    }
    var length = JsEngine().runCode("ComicSource.sources.$_key.explore.length");
    var pages = <ExplorePageData>[];
    for (int i=0; i<length; i++) {
      final String title = _getValue("explore[$i].title");
      final String type = _getValue("explore[$i].type");
      if (type == "hitomi" && _key == "hitomi") {
        final sourceKey = _key!;
        final exploreIndex = i;
        pages.add(ExplorePageData.named(
          title: title,
          type: ExplorePageType.override,
          overridePageBuilder: (context) => HitomiHomePage(
            loadPage: (page, sort, language) async {
              try {
                final res = await JsEngine().runCode(
                    "ComicSource.sources.$sourceKey.explore[$exploreIndex].load("
                    "${jsonEncode(page)}, ${jsonEncode(sort)}, ${jsonEncode(language)})");
                if (res is! Map || res["comics"] is! List) {
                  return const Res.error("Invalid response from hitomi explore");
                }
                return Res<List<BaseComic>>(
                  (res["comics"] as List)
                      .map((e) => CustomComic.fromJson(e, sourceKey))
                      .toList(),
                  subData: res["maxPage"],
                );
              } catch (e, s) {
                log("$e\n$s", "Network", LogLevel.error);
                return Res.error(e.toString());
              }
            },
          ),
        ));
        continue;
      }
      Future<Res<List<ExplorePagePart>>> Function()? loadMultiPart;
      Future<Res<List<BaseComic>>> Function(int page)? loadPage;
      Future<Res<List<Object>>> Function(int index)? loadMixed;
      if (type == "singlePageWithMultiPart") {
        loadMultiPart = () async {
          try {
            var res = await JsEngine()
                .runCode("ComicSource.sources.$_key.explore[$i].load()");
            if (res == null || res is! Map) {
              return Res.error("Invalid response from explore load");
            }
            var keys = res.keys.toList();
            return Res(List.from(keys.map((e) {
              var comics = res[e];
              if (comics == null || comics is! List) {
                return ExplorePagePart(e, [], null);
              }
              return ExplorePagePart(
                e,
                comics.map<CustomComic>((e) => CustomComic.fromJson(e, _key!)).toList(),
                null);
            })));
          } catch (e, s) {
            log("$e\n$s", "Data Analysis", LogLevel.error);
            return Res.error(e.toString());
          }
        };
      } else if (type == "multiPageComicList" &&
          _key == "ehentai" &&
          !_checkExists("explore[$i].load") &&
          _checkExists("explore[$i].loadNext")) {
        var cachedPages = <List<BaseComic>>[];
        var nextTokens = <String?>[null];
        loadPage = (int page) async {
          try {
            if (page < 1) return const Res.error("Invalid page");
            if (page == 1) {
              cachedPages = <List<BaseComic>>[];
              nextTokens = <String?>[null];
            }
            // Keep each refresh separate from any older pending request.
            final loaded = cachedPages;
            final tokens = nextTokens;
            while (loaded.length < page && loaded.length < tokens.length) {
              final token = tokens[loaded.length];
              final res = await JsEngine().runCode(
                  "ComicSource.sources.$_key.explore[$i].loadNext(${jsonEncode(token)})");
              if (res is! Map || res["comics"] is! List) {
                return const Res.error("Invalid response from explore loadNext");
              }
              final comics = (res["comics"] as List)
                  .map<BaseComic>((e) => CustomComic.fromJson(e, _key!))
                  .toList();
              final next = res["next"] as String?;
              loaded.add(comics);
              if (next != null && !tokens.contains(next)) tokens.add(next);
            }
            return Res<List<BaseComic>>(
              page <= loaded.length
                  ? List<BaseComic>.of(loaded[page - 1])
                  : <BaseComic>[],
              subData: loaded.length == tokens.length ? loaded.length : null,
            );
          } catch (e, s) {
            log("$e\n$s", "Network", LogLevel.error);
            return Res.error(e.toString());
          }
        };
      } else if (type == "multiPageComicList") {
        loadPage = (int page) async {
          try {
            var res = await JsEngine()
                .runCode("ComicSource.sources.$_key.explore[$i].load(${jsonEncode(page)})");
            return Res(
                List.generate(res["comics"].length,
                        (index) => CustomComic.fromJson(res["comics"][index], _key!)),
                subData: res["maxPage"]);
          } catch (e, s) {
            log("$e\n$s", "Network", LogLevel.error);
            return Res.error(e.toString());
          }
        };
      } else if (type == "multiPartPage") {
        loadMultiPart = () async {
          try {
            var res = await JsEngine()
                .runCode("ComicSource.sources.$_key.explore[$i].load()");
            if (res == null || res is! List) {
              return Res.error("Invalid response from explore load");
            }
            return Res(List.from(res.map((e) {
              var comics = e['comics'];
              final viewMore = _parseExploreViewMore(e['viewMore']);
              if (comics == null || comics is! List) {
                return ExplorePagePart(e['title'] ?? "", [], viewMore);
              }
              return ExplorePagePart(
                e['title'] ?? "",
                comics.map<CustomComic>((e) => CustomComic.fromJson(e, _key!)).toList(),
                viewMore);
            })));
          } catch (e, s) {
            log("$e\n$s", "Data Analysis", LogLevel.error);
            return Res.error(e.toString());
          }
        };
      } else if (type == "mixed") {
        loadMixed = (index) async {
          try {
            var res = await JsEngine()
                .runCode("ComicSource.sources.$_key.explore[$i].load(${jsonEncode(index)})");
            if (res == null || res is! Map) {
              return Res.error("Invalid response from explore load");
            }
            var list = <Object>[];
            var data = res['data'];
            if (data == null || data is! List) {
              return Res.error("Invalid data from explore load");
            }
            for (var item in data) {
              if (item is List) {
                list.add(item.map<CustomComic>((e) => CustomComic.fromJson(e, _key!)).toList());
              } else if (item is Map) {
                var comics = item['comics'];
                final viewMore = _parseExploreViewMore(item['viewMore']);
                if (comics == null || comics is! List) {
                  list.add(ExplorePagePart(item['title'] ?? "", [], viewMore));
                } else {
                  list.add(ExplorePagePart(
                    item['title'] ?? "",
                    comics.map<CustomComic>((e) => CustomComic.fromJson(e, _key!)).toList(),
                    viewMore));
                }
              }
            }
            return Res(list, subData: res['maxPage']);
          } catch (e, s) {
            log("$e\n$s", "Network", LogLevel.error);
            return Res.error(e.toString());
          }
        };
      }
      pages.add(ExplorePageData.named(
          title: title,
          type: switch (type) {
            "singlePageWithMultiPart" =>
              ExplorePageType.singlePageWithMultiPart,
            "multiPageComicList" => ExplorePageType.multiPageComicList,
            "multiPartPage" => ExplorePageType.singlePageWithMultiPart,
            "mixed" => ExplorePageType.mixed,
            _ =>
              throw ComicSourceParseException("Unknown explore page type $type")
          },
          loadPage: loadPage,
          loadMultiPart: loadMultiPart,
          loadMixed: loadMixed));
    }
    return pages;
  }

  CategoryData? _loadCategoryData() {
    var doc = _getValue("category");

    if (_key == "ehentai" && doc?["native"] == "ehentai") {
      return ehCategory;
    }

    if (doc?["title"] == null) {
      return null;
    }

    final String title = doc["title"];
    final bool? enableRankingPage = doc["enableRankingPage"];

    var categoryParts = <BaseCategoryPart>[];

    var parts = doc["parts"];
    if (parts == null || parts is! List) {
      return null;
    }

    for (var c in parts) {
      if (c == null || c is! Map) continue;
      final String name = c["name"] ?? "";
      final String type = c["type"] ?? "fixed";
      var categories = c["categories"];
      if (categories == null || categories is! List) continue;
      
      // Support venera format: categories is List<Map> with 'label' and 'target'
      if (categories.isNotEmpty && categories[0] is Map) {
        // Venera format: create CategoryItems with targets
        var categoryItems = categories.map<CategoryItem>((e) {
          var label = e['label']?.toString() ?? "";
          var target = e['target'] != null 
              ? PageJumpTarget.parse(_key!, e['target'])
              : null;
          return CategoryItem(label, target);
        }).toList();
        
        if (type == "fixed") {
          categoryParts.add(FixedCategoryPart.fromItems(
              name, categoryItems, "category"));
        }
      } else {
        // Picacomic format: categories is List<String>
        List<String> tags = List<String>.from(categories);
        final String itemType = c["itemType"] ?? "category";
        final List<String>? categoryParams =
            c["categoryParams"] == null ? null : List<String>.from(c["categoryParams"]);
        if (type == "fixed") {
          categoryParts
              .add(FixedCategoryPart(name, tags, itemType, categoryParams));
        } else if (type == "random") {
          categoryParts.add(
              RandomCategoryPart(name, tags, c["randomNumber"] ?? 1, itemType));
        }
      }
    }

    var buttons = <CategoryButtonData>[];
    var buttonList = doc["buttons"];
    if (buttonList != null && buttonList is List) {
      for (var b in buttonList) {
        if (b is! Map) continue;
        var label = b["label"];
        var action = b["action"];
        if (label is! String || label.isEmpty || action is! Map) continue;
        buttons.add(CategoryButtonData(
          label: label,
          action: Map<String, dynamic>.from(action),
        ));
      }
    }

    return CategoryData(
        title: title,
        categories: categoryParts,
        enableRankingPage: enableRankingPage ?? false,
        key: _key == "jm" ? _key! : doc["key"] ?? title,
        buttons: buttons);
  }

  CategoryComicsData? _loadCategoryComicsData() {
    if (!_checkExists("categoryComics")) return null;
    var options = <CategoryComicsOptions>[];
    var optionList = _getValue("categoryComics.optionList");
    if (optionList != null && optionList is List) {
      for (var element in optionList) {
        if (element == null || element is! Map) continue;
        LinkedHashMap<String, String> map = LinkedHashMap<String, String>();
        var elementOptions = element["options"];
        if (elementOptions != null && elementOptions is List) {
          for (var option in elementOptions) {
            if (option is! String || option.isEmpty || !option.contains("-")) {
              continue;
            }
            var split = option.split("-");
            var key = split.removeAt(0);
            var value = split.join("-");
            map[key] = value;
          }
        }
        options.add(
            CategoryComicsOptions(
              map,
              List<String>.from(element["notShowWhen"] ?? []),
              element["showWhen"] == null ? null : List<String>.from(element["showWhen"])
            ));
      }
    }
    CategoryOptionsLoader? optionsLoader;
    if (_key == "jm" &&
        optionList == null &&
        _checkExists("categoryComics.optionLoader")) {
      optionsLoader = (category, param) async {
        try {
          final res = await JsEngine().runCode("""
            ComicSource.sources.$_key.categoryComics.optionLoader(
              ${jsonEncode(category)}, ${jsonEncode(param)})
          """);
          if (res is! List) {
            return Res.error("Invalid category options: expected a list");
          }
          final result = <CategoryComicsOptions>[];
          for (final element in res) {
            final map = LinkedHashMap<String, String>();
            for (final option in element["options"]) {
              final separator = (option as String).indexOf("-");
              if (separator < 0) continue;
              map[option.substring(0, separator)] =
                  option.substring(separator + 1);
            }
            if (map.isEmpty) {
              return Res.error("No category options available");
            }
            result.add(CategoryComicsOptions.named(
              label: element["label"] ?? "",
              options: map,
              notShowWhen: List<String>.from(element["notShowWhen"] ?? []),
              showWhen: element["showWhen"] == null
                  ? null
                  : List<String>.from(element["showWhen"]),
            ));
          }
          return Res(result);
        } catch (e, s) {
          log("$e\n$s", "Network", LogLevel.error);
          return Res.error(e.toString());
        }
      };
    }
    RankingData? rankingData;
    if(_checkExists("categoryComics.ranking")){
      var options = <String, String>{};
      for(var option in _getValue("categoryComics.ranking.options")){
        if(option.isEmpty || !option.contains("-")){
          continue;
        }
        var split = option.split("-");
        var key = split.removeAt(0);
        var value = split.join("-");
        options[key] = value;
      }
      rankingData = RankingData(options, (option, page) async{
        try {
          var res = await JsEngine().runCode("""
            ComicSource.sources.$_key.categoryComics.ranking.load(
              ${jsonEncode(option)}, ${jsonEncode(page)})
          """);
          return Res(
              List.generate(res["comics"].length,
                      (index) => CustomComic.fromJson(res["comics"][index], _key!)),
              subData: res["maxPage"]);
        } catch (e, s) {
          log("$e\n$s", "Network", LogLevel.error);
          return Res.error(e.toString());
        }
      });
    }
    return CategoryComicsData(options, (category, param, options, page) async {
      try {
        var res = await JsEngine().runCode("""
          ComicSource.sources.$_key.categoryComics.load(
            ${jsonEncode(category)}, 
            ${jsonEncode(param)}, 
            ${jsonEncode(options)}, 
            ${jsonEncode(page)}
          )
        """);
        return Res(
            List.generate(res["comics"].length,
                (index) => CustomComic.fromJson(res["comics"][index], _key!)),
            subData: res["maxPage"]);
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    }, rankingData: rankingData, optionsLoader: optionsLoader);
  }

  SearchPageData? _loadSearchData() {
    if (!_checkExists("search")) return null;
    var options = <SearchOptions>[];
    var optionList = _getValue("search.optionList");
    if (optionList != null && optionList is List) {
      for (var element in optionList) {
        if (element == null || element is! Map) continue;
        LinkedHashMap<String, String> map = LinkedHashMap<String, String>();
        var elementOptions = element["options"];
        if (elementOptions != null && elementOptions is List) {
          for (var option in elementOptions) {
            if (option is! String || option.isEmpty || !option.contains("-")) {
              continue;
            }
            var split = option.split("-");
            var key = split.removeAt(0);
            var value = split.join("-");
            map[key] = value;
          }
        }
        options.add(SearchOptions(map, element["label"]?.toString() ?? "",
            type: _key == "ehentai" ? element["type"] ?? "select" : "select",
            defaultValue: _key == "ehentai" && element["default"] != null
                ? (element["default"] is List
                    ? jsonEncode(element["default"])
                    : element["default"].toString())
                : null));
      }
    }
    final ehPages = <String, List<List<BaseComic>>>{};
    final ehTokens = <String, List<String?>>{};
    return SearchPageData.named(
      searchOptions: options,
      enableLanguageFilter: switch (_getValue("search.enableLanguageFilter")) {
        bool value => value,
        _ => _key == "ehentai" || _key == "nhentai",
      },
      enableTagsSuggestions: switch (_getValue("search.enableTagsSuggestions")) {
        bool value => value,
        _ => _key == "ehentai" || _key == "nhentai",
      },
      loadPage: (keyword, page, searchOption) async {
      try {
        // Check if search.load exists, otherwise use search.loadNext (Venera compatibility)
        var hasLoad = _checkExists("search.load");
        if (_key == "ehentai" && !hasLoad) {
          if (page < 1) return const Res.error("Invalid page");
          final query = jsonEncode([keyword, searchOption]);
          if (page == 1 || !ehPages.containsKey(query)) {
            if (ehPages.length >= 8 && !ehPages.containsKey(query)) {
              final oldest = ehPages.keys.first;
              ehPages.remove(oldest);
              ehTokens.remove(oldest);
            }
            ehPages[query] = <List<BaseComic>>[];
            ehTokens[query] = <String?>[null];
          }
          final loaded = ehPages[query]!;
          final tokens = ehTokens[query]!;
          while (loaded.length < page && loaded.length < tokens.length) {
            final result = await JsEngine().runCode(
                "ComicSource.sources.$_key.search.loadNext("
                "${jsonEncode(keyword)}, ${jsonEncode(searchOption)}, "
                "${jsonEncode(tokens[loaded.length])})");
            if (result is! Map || result["comics"] is! List) {
              return const Res.error("Invalid response from search.loadNext");
            }
            final comics = (result["comics"] as List)
                .map<BaseComic>((e) => CustomComic.fromJson(e, _key!))
                .toList();
            final next = result["next"] as String?;
            loaded.add(comics);
            if (next != null && !tokens.contains(next)) tokens.add(next);
          }
          return Res<List<BaseComic>>(
            page <= loaded.length
                ? List<BaseComic>.of(loaded[page - 1])
                : <BaseComic>[],
            subData: loaded.length == tokens.length ? loaded.length : null,
          );
        }
        String jsCode;
        if (hasLoad) {
          jsCode = """
            ComicSource.sources.$_key.search.load(
              ${jsonEncode(keyword)}, ${jsonEncode(searchOption)}, ${jsonEncode(page)})
          """;
        } else {
          // Venera uses loadNext with next token instead of page number
          jsCode = """
            ComicSource.sources.$_key.search.loadNext(
              ${jsonEncode(keyword)}, ${jsonEncode(searchOption)}, ${jsonEncode(page == 1 ? null : page.toString())})
          """;
        }
        var res = await JsEngine().runCode(jsCode);
        return Res(
            List.generate(res["comics"].length,
                (index) => CustomComic.fromJson(res["comics"][index], _key!)),
            subData: res["maxPage"]);
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    });
  }

  LoadComicFunc? _parseLoadComicFunc() {
    return (id) async {
      try {
        var res = await JsEngine().runCode("""
          ComicSource.sources.$_key.comic.loadInfo(${jsonEncode(id)})
        """);
        if (res == null || res is! Map) {
          return Res.error("Invalid response from loadInfo");
        }
        var tags = <String, List<String>>{};
        var tagsData = res["tags"];
        if (tagsData is Map) {
          // Handle both Dart Map and JavaScript Map/Object
          for (var entry in tagsData.entries) {
            var key = entry.key.toString();
            var value = entry.value;
            if (value is List) {
              tags[key] = List<String>.from(value);
            } else if (value is Iterable) {
              tags[key] = value.map((e) => e.toString()).toList();
            } else {
              tags[key] = [value.toString()];
            }
          }
        }
        var recommend = res["recommend"];
        List<CustomComic>? recommendComics;
        if (recommend is List) {
          recommendComics = recommend.map((e) => CustomComic.fromJson(e, _key!)).toList();
        }
        ComicChapters? chapters;
        var chaptersData = res["chapters"];
        if (chaptersData != null) {
          chapters = ComicChapters.fromJsonOrNull(chaptersData);
        }
        // Check if comic has loadThumbnails function (Venera compatibility)
        Future<Res<List<String>>> Function(String, int)? thumbnailLoader;
        List<String>? initialThumbnails;
        int thumbnailMaxPage = res["thumbnailMaxPage"] ?? 1;
        final ehNextTokens = <int, String?>{1: null};
        var hasLoadThumbnails = _checkExists("comic.loadThumbnails");
        if (hasLoadThumbnails) {
          // If loadInfo didn't return thumbnails, call loadThumbnails to get initial thumbnails
          if (res["thumbnails"] == null || (res["thumbnails"] is List && (res["thumbnails"] as List).isEmpty)) {
            try {
              var thumbnailResult = await JsEngine().runCode("""
                ComicSource.sources.$_key.comic.loadThumbnails(${jsonEncode(id)}, null)
              """);
              if (thumbnailResult is Map && thumbnailResult["thumbnails"] is List) {
                initialThumbnails = List<String>.from(thumbnailResult["thumbnails"]);
                // Get max page from result if available
                if (thumbnailResult["next"] != null) {
                  // If there's a next page, estimate max pages (ehentai typically has 20-40 thumbs per page)
                  thumbnailMaxPage = 10; // Default to a reasonable number
                }
                if (_key == "ehentai") {
                  ehNextTokens[2] = thumbnailResult["next"]?.toString();
                  thumbnailMaxPage = (thumbnailResult["maxPage"] as num?)
                          ?.toInt() ??
                      thumbnailMaxPage;
                }
              }
            } catch (e) {
              // Ignore error, thumbnails will be loaded on demand
            }
          }

          thumbnailLoader = (String comicId, int page) async {
            if (_key == "ehentai" && initialThumbnails != null) {
              final token = ehNextTokens[page];
              if (token == null) return const Res(<String>[]);
              try {
                final result = await JsEngine().runCode("""
                  ComicSource.sources.$_key.comic.loadThumbnails(${jsonEncode(comicId)}, ${jsonEncode(token)})
                """);
                if (result is! Map || result["thumbnails"] is! List) {
                  return const Res.error("No thumbnails");
                }
                ehNextTokens[page + 1] = result["next"]?.toString();
                return Res(List<String>.from(result["thumbnails"]));
              } catch (e) {
                return Res.error(e.toString());
              }
            }
            // ThumbnailsData calls load(current + 1), so page 2 is first load
            // Convert to 0-based index for ehentai: page 2 -> "0", page 3 -> "1", etc.
            String? nextToken;
            if (page >= 2) {
              nextToken = (page - 2).toString();
            }
            var result = await JsEngine().runCode("""
              ComicSource.sources.$_key.comic.loadThumbnails(${jsonEncode(comicId)}, ${jsonEncode(nextToken)})
            """);
            if (result is Map && result["thumbnails"] is List) {
              return Res(List<String>.from(result["thumbnails"]));
            }
            return const Res.error("No thumbnails");
          };
        }

        var uploader = res["uploader"] is Map
            ? UploaderInfo.fromJson(Map<String, dynamic>.from(res["uploader"]))
            : null;
        return Res(ComicInfoData(
            res["title"] ?? "",
            // "subtitle" ( assets/init.js),
            // "subTitle"
            res["subTitle"] ?? res["subtitle"] ?? "",
            res["cover"] ?? "",
            res["description"] ?? "",
            tags,
            chapters,
            initialThumbnails ?? ListOrNull.from(res["thumbnails"]),
            thumbnailLoader,
            thumbnailMaxPage,
            recommendComics,
            _key!,
            id,
            isFavorite: res["isFavorite"],
            subId: res["subId"],
            stars: res["stars"] != null ? (res["stars"] as num).toDouble() : null,
            pages: switch (res["pages"] ?? res["maxPage"]) {
              num value when value.isFinite => value.toInt(),
              String value => int.tryParse(value),
              _ => null,
            },
            likesCount: switch (res["likesCount"]) {
              num value when value.isFinite => value.toInt(),
              String value => int.tryParse(value),
              _ => null,
            },
            isLiked: res["isLiked"] is bool ? res["isLiked"] : null,
            commentsCount: switch (res["commentsCount"]) {
              num value when value.isFinite => value.toInt(),
              String value => int.tryParse(value),
              _ => null,
            },
            url: res["url"] is String ? res["url"] : null,
            uploader: uploader));
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    };
  }

  LoadComicPagesFunc? _parseLoadComicPagesFunc() {
    return (id, ep) async {
      try {
        var res = await JsEngine().runCode("""
          ComicSource.sources.$_key.comic.loadEp(${jsonEncode(id)}, ${jsonEncode(ep)})
        """);
        if (res == null || res is! Map) {
          return Res.error("Invalid response from loadEp");
        }
        var images = res["images"];
        if (images == null || images is! List) {
          return Res.error("No images found");
        }
        return Res(List<String>.from(images));
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    };
  }

  FavoriteData? _loadFavoriteData() {
    if (!_checkExists("favorites")) return null;

    final bool multiFolder = _getValue("favorites.multiFolder");

    final favoritePages = <String, List<List<BaseComic>>>{};
    final favoriteTokens = <String, List<String?>>{};
    Future<void> favoriteQueue = Future.value();

    Future<Res<T>> retryZone<T>(Future<Res<T>> Function() func) async{
      final source = ComicSource.find(_key!);
      if (source == null || source.isBuiltIn) {
        return const Res.error("Comic Source Not Found");
      }
      if(!source.isLogin){
        return const Res.error("Not login");
      }
      var res = await func();
      if (res.error && res.errorMessage!.contains("Login expired")) {
        if (!identical(ComicSource.find(_key!), source)) {
          return const Res.error("Comic Source Not Found");
        }
        var reLoginRes = await source.reLogin();
        if (!reLoginRes) {
          return Res.error(_key == 'copy_manga'
              ? copyMangaReLoginFailedMessage
              : 'Login expired and re-login failed');
        } else {
          favoritePages.clear();
          favoriteTokens.clear();
          return func();
        }
      }
      return res;
    }

    Future<Res<bool>> addOrDelFavFunc(comicId, folderId, isAdding) async {
      func() async {
        try {
          await JsEngine().runCode("""
            ComicSource.sources.$_key.favorites.addOrDelFavorite(
              ${jsonEncode(comicId)}, ${jsonEncode(folderId)}, ${jsonEncode(isAdding)})
          """);
          return const Res(true);
        } catch (e, s) {
          log("$e\n$s", "Network", LogLevel.error);
          return Res<bool>.error(e.toString());
        }
      }

      return retryZone(func);
    }

    Future<Res<List<BaseComic>>> loadComic(int page, [String? folder]) async {
      Future<Res<List<BaseComic>>> func() async{
        try {
          if (!_checkExists("favorites.loadComics") &&
              _checkExists("favorites.loadNext")) {
            if (page < 1) return const Res.error("Invalid page");
            final query = jsonEncode([ComicSource.find(_key!)?.data["account"], folder]);
            if (page == 1 || !favoritePages.containsKey(query)) {
              if (!favoritePages.containsKey(query) && favoritePages.length >= 8) {
                final oldest = favoritePages.keys.first;
                favoritePages.remove(oldest);
                favoriteTokens.remove(oldest);
              }
              favoritePages[query] = <List<BaseComic>>[];
              favoriteTokens[query] = <String?>[null];
            }
            final loaded = favoritePages[query]!;
            final tokens = favoriteTokens[query]!;
            while (loaded.length < page && loaded.length < tokens.length) {
              final result = await JsEngine().runCode("""
                ComicSource.sources.$_key.favorites.loadNext(
                  ${jsonEncode(tokens[loaded.length])}, ${jsonEncode(folder)})
              """);
              if (result is! Map || result["comics"] is! List) {
                return const Res.error("Invalid response from favorites.loadNext");
              }
              final next = result["next"]?.toString();
              loaded.add((result["comics"] as List)
                  .map<BaseComic>((e) => CustomComic.fromJson(e, _key!)).toList());
              if (next != null && !tokens.contains(next)) tokens.add(next);
            }
            return Res<List<BaseComic>>(
              page <= loaded.length ? List.of(loaded[page - 1]) : <BaseComic>[],
              subData: loaded.length == tokens.length ? loaded.length : null,
            );
          }
          var res = await JsEngine().runCode("""
            ComicSource.sources.$_key.favorites.loadComics(
              ${jsonEncode(page)}, ${jsonEncode(folder)})
          """);
          return Res(
              List.generate(res["comics"].length,
                      (index) => CustomComic.fromJson(res["comics"][index], _key!)),
              subData: res["maxPage"]);
        } catch (e, s) {
          log("$e\n$s", "Network", LogLevel.error);
          return Res.error(e.toString());
        }
      }
      // A refresh and an import can share the same folder cursor.
      final previous = favoriteQueue;
      final completed = Completer<void>();
      favoriteQueue = completed.future;
      await previous;
      try {
        return await retryZone(func);
      } finally {
        completed.complete();
      }
    }

    Future<Res<Map<String, String>>> Function([String? comicId])? loadFolders;

    Future<Res<bool>> Function(String name)? addFolder;

    Future<Res<bool>> Function(String key)? deleteFolder;

    if(multiFolder) {
      loadFolders = ([String? comicId]) async {
        Future<Res<Map<String, String>>> func() async{
          try {
            var res = await JsEngine().runCode("""
            ComicSource.sources.$_key.favorites.loadFolders(${jsonEncode(comicId)})
          """);
            List<String>? subData;
            if(res["favorited"] != null){
              subData = List.from(res["favorited"]);
            }
            return Res(Map.from(res["folders"]), subData: subData);
          } catch (e, s) {
            log("$e\n$s", "Network", LogLevel.error);
            return Res.error(e.toString());
          }
        }

        return retryZone(func);
      };
      addFolder = (name) async {
        try {
          await JsEngine().runCode("""
            ComicSource.sources.$_key.favorites.addFolder(${jsonEncode(name)})
          """);
          return const Res(true);
        } catch (e, s) {
          log("$e\n$s", "Network", LogLevel.error);
          return Res.error(e.toString());
        }
      };
      deleteFolder = (key) async {
        try {
          await JsEngine().runCode("""
            ComicSource.sources.$_key.favorites.deleteFolder(${jsonEncode(key)})
          """);
          return const Res(true);
        } catch (e, s) {
          log("$e\n$s", "Network", LogLevel.error);
          return Res.error(e.toString());
        }
      };
    }

    return FavoriteData(
        key: _key!,
        title: _name!,
        multiFolder: multiFolder,
        loadComic: loadComic,
        loadFolders: loadFolders,
        addFolder: addFolder,
        deleteFolder: deleteFolder,
        addOrDelFavorite: addOrDelFavFunc,
    );
  }

  CommentsLoader? _parseCommentsLoader(){
    if(!_checkExists("comic.loadComments")) return null;
    return (id, subId, page, replyTo) async {
      try {
        var res = await JsEngine().runCode("""
          ComicSource.sources.$_key.comic.loadComments(
            ${jsonEncode(id)}, ${jsonEncode(subId)}, ${jsonEncode(page)}, ${jsonEncode(replyTo)})
        """);
        if (res == null || res is! Map) {
          return Res.error("Invalid response from loadComments");
        }
        var comments = res["comments"];
        if (comments == null || comments is! List) {
          return Res([]);
        }
        return Res(
            comments.map((e) {
              String content = e["content"] ?? "";
              if (_key == "ehentai") {
                // Prime returns HTML; PicaComic's comment widget is plain text.
                content = html.parseFragment(content
                    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
                    .replaceAll(
                        RegExp(r'</(?:p|div)>', caseSensitive: false), '\n'))
                    .text ?? '';
              }
              var avatar = e["avatar"];
              if (avatar is String && avatar.isEmpty) {
                avatar = null;
              }
              return Comment(
                  e["userName"] ?? "", avatar, content,
                  e["time"] ?? "", e["replyCount"],
                  e["id"]?.toString() ?? "",
                  score: e["score"],
                  isLiked: e["isLiked"],
                  voteStatus: e["voteStatus"]);
            }).toList(),
            subData: res["maxPage"]);
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    };
  }

  SendCommentFunc? _parseSendCommentFunc(){
    if(!_checkExists("comic.sendComment")) return null;
    return (id, subId, content, replyTo) async {
      Future<Res<bool>> func() async{
        try {
          await JsEngine().runCode("""
            ComicSource.sources.$_key.comic.sendComment(
              ${jsonEncode(id)}, ${jsonEncode(subId)}, ${jsonEncode(content)}, ${jsonEncode(replyTo)})
          """);
          return const Res(true);
        } catch (e, s) {
          log("$e\n$s", "Network", LogLevel.error);
          return Res.error(e.toString());
        }
      }
      var res = await func();
      if(res.error && res.errorMessage!.contains("Login expired")){
        var reLoginRes = await ComicSource.find(_key!)!.reLogin();
        if (!reLoginRes) {
          return Res.error(_key == 'copy_manga'
              ? copyMangaReLoginFailedMessage
              : 'Login expired and re-login failed');
        } else {
          return func();
        }
      }
      return res;
    };
  }

  VoteCommentFunc? _parseVoteCommentFunc() {
    if (!_checkExists("comic.voteComment")) return null;
    return (id, subId, commentId, isUp, isCancel) async {
      try {
        var res = await JsEngine().runCode("""
          ComicSource.sources.$_key.comic.voteComment(${jsonEncode(id)}, ${jsonEncode(subId)}, ${jsonEncode(commentId)}, ${jsonEncode(isUp)}, ${jsonEncode(isCancel)})
        """);
        return Res(res is num ? res.toInt() : null);
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    };
  }

  LikeCommentFunc? _parseLikeCommentFunc() {
    if (!_checkExists("comic.likeComment")) return null;
    return (id, subId, commentId, isLiking) async {
      try {
        var res = await JsEngine().runCode("""
          ComicSource.sources.$_key.comic.likeComment(${jsonEncode(id)}, ${jsonEncode(subId)}, ${jsonEncode(commentId)}, ${jsonEncode(isLiking)})
        """);
        return Res(res is num ? res.toInt() : null);
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    };
  }

  LikeComicFunc? _parseLikeComicFunc() {
    if (!_checkExists("comic.likeComic")) return null;
    return (id, isLiking) async {
      try {
        await JsEngine().runCode("""
          ComicSource.sources.$_key.comic.likeComic(${jsonEncode(id)}, ${jsonEncode(isLiking)})
        """);
        return const Res(null);
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    };
  }

  ChapterCommentsLoader? _parseChapterCommentsLoader(){
    if(!_checkExists("comic.loadChapterComments")) return null;
    return (comicId, epId, page, replyTo) async {
      try {
        var res = await JsEngine().runCode("""
          ComicSource.sources.$_key.comic.loadChapterComments(
            ${jsonEncode(comicId)}, ${jsonEncode(epId)}, ${jsonEncode(page)}, ${jsonEncode(replyTo)})
        """);
        if (res == null || res is! Map) {
          return Res.error("Invalid response from loadChapterComments");
        }
        var comments = res["comments"];
        if (comments == null || comments is! List) {
          return Res([]);
        }
        return Res(
            comments.map((e) => Comment(
                e["userName"] ?? "", e["avatar"] ?? "", e["content"] ?? "", e["time"] ?? "", e["replyCount"] ?? 0, e["id"]?.toString() ?? "",
                score: e["score"],
                isLiked: e["isLiked"],
                voteStatus: e["voteStatus"]
            )).toList(),
            subData: res["maxPage"]);
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    };
  }

  SendChapterCommentFunc? _parseSendChapterCommentFunc(){
    if(!_checkExists("comic.sendChapterComment")) return null;
    return (comicId, epId, content, replyTo) async {
      try {
        var res = await JsEngine().runCode("""
          ComicSource.sources.$_key.comic.sendChapterComment(
            ${jsonEncode(comicId)}, ${jsonEncode(epId)}, ${jsonEncode(content)}, ${jsonEncode(replyTo)})
        """);
        if (res == null) {
          return Res.error("Invalid response from sendChapterComment");
        }
        return const Res(true);
      } catch (e, s) {
        log("$e\n$s", "Network", LogLevel.error);
        return Res.error(e.toString());
      }
    };
  }

  GetImageLoadingConfigFunc? _parseImageLoadingConfigFunc(){
    if(!_checkExists("comic.onImageLoad")){
      return null;
    }
    return (imageKey, comicId, ep) async {
      var res = await JsEngine().runCode("""
          ComicSource.sources.$_key.comic.onImageLoad(
            ${jsonEncode(imageKey)}, ${jsonEncode(comicId)}, ${jsonEncode(ep)})
        """);
      if(res is! Map) {
        Log.error("Network", "function onImageLoad return invalid data: ${res.runtimeType}");
        throw "function onImageLoad return invalid data";
      }
      return res as Map<String, dynamic>;
    };
  }

  GetThumbnailLoadingConfigFunc? _parseThumbnailLoadingConfigFunc(){
    if(!_checkExists("comic.onThumbnailLoad")){
      return null;
    }
    return (imageKey) async {
      var res = await JsEngine().runCode("""
          ComicSource.sources.$_key.comic.onThumbnailLoad(${jsonEncode(imageKey)})
        """);
      if(res is! Map) {
        Log.error("Network", "function onThumbnailLoad return invalid data");
        throw "function onThumbnailLoad return invalid data";
      }
      return res as Map<String, dynamic>;
    };
  }

  /// Parse venera format settings from JS
  Map<String, dynamic> _parseVeneraSettings() {
    var settings = _getValue("settings");
    if (settings == null || settings is! Map) {
      return const {};
    }
    // Convert to a simple Map<String, dynamic>
    var result = <String, dynamic>{};
    for (var entry in settings.entries) {
      if (entry.key is! String) continue;
      var value = entry.value;
      if (value is Map) {
        var settingMap = <String, dynamic>{};
        for (var e in value.entries) {
          if (e.key is String) {
            settingMap[e.key] = e.value;
          }
        }
        result[entry.key] = settingMap;
      }
    }
    return result;
  }
}
