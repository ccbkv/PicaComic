import 'dart:io' as io;

import 'package:app_links/app_links.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/foundation/cache_manager.dart';
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/image_translation/pre_translation_tasks.dart';
import 'package:pica_comic/foundation/image_translation/translation_store.dart';
import 'package:pica_comic/foundation/js_engine.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/pages/follow_updates_page.dart';
import 'package:pica_comic/pages/settings/app_updater.dart';
import 'package:pica_comic/network/cookie_jar.dart';
import 'package:pica_comic/network/http_proxy.dart';
import 'package:pica_comic/network/jm_network/jm_network.dart';
import 'package:pica_comic/network/picacg_network/models.dart';
import 'package:pica_comic/utils/app_links.dart';
import 'package:pica_comic/utils/background_service.dart';
import 'package:pica_comic/utils/cache_auto_clear.dart';
import 'package:pica_comic/utils/io_extensions.dart';
import 'package:pica_comic/utils/io_tools.dart';
import 'package:pica_comic/utils/ohos_device_info.dart';
import 'package:pica_comic/utils/opencc.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:pica_comic/utils/android_first_use_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:workmanager/workmanager.dart';

import 'base.dart';
import 'foundation/comic_source/built_in/ehentai.dart';
import 'foundation/comic_source/built_in/ht_manga.dart';
import 'foundation/comic_source/built_in/jm.dart';
import 'foundation/comic_source/built_in/nhentai.dart';
import 'foundation/comic_source/built_in/picacg.dart';
import 'foundation/app.dart';
import 'foundation/ohos_path_provider.dart';
import 'foundation/ohos_shared_preferences_store.dart';
import 'foundation/ohos_sqlite.dart';
import 'foundation/platform_utils.dart';
import 'network/nhentai_network/nhentai_main_network.dart';
import 'package:pica_comic/utils/font_manager.dart';

Future<void> init() async {
  try {
    OhosPathProvider.registerIfNeeded();
    configureOhosSqlite();
    await App.init();
    await OhosDeviceInfoBridge.initialize();
    if (PlatformUtils.isOhos) {
      SharedPreferencesStorePlatform.instance =
          OhosSharedPreferencesStore("${App.dataPath}/shared_prefs.json");
    }
    await FontManager().init();
    await FontManager().init();
    io.File? logFile = io.File("${App.dataPath}/log.txt");
    if (App.isAndroid) {
      var externalDirectory = await getExternalStorageDirectory();
      if (externalDirectory != null) {
        logFile = io.File("${externalDirectory.path}/log.txt");
      }
    }
    if (App.isIOS) {
      logFile = null;
    }
    LogManager.rotateLogFile(logFile);
    LogManager.addLog(LogLevel.info, "App Status", "Start initialization.");

    // 安全读取应用数据
    try {
      var dataReadSuccess = await appdata.readData();
      if (!dataReadSuccess) {
        LogManager.addLog(LogLevel.warning, "Init",
            "Failed to read some app data, using defaults");
      }
    } catch (e) {
      LogManager.addLog(
          LogLevel.error, "Init", "Critical error reading app data: $e");
      // 尝试重新初始化应用数据
      try {
        appdata = Appdata();
        await appdata.readData();
      } catch (e2) {
        LogManager.addLog(
            LogLevel.error, "Init", "Failed to reinitialize app data: $e2");
      }
    }
    Log.syncVerboseNetwork(
      appdata.settings.length > 112 && appdata.settings[112] == "1",
    );

    SingleInstanceCookieJar("${App.dataPath}/cookies.db");
    HttpProxyServer.createConfigFile();
    if (appdata.settings[58] == "1") {
      HttpProxyServer.startServer();
    }
    startClearCache();
    AutoUpdater.cleanupResidualApks();
    if (App.isAndroid) {
      final appLinks = AppLinks();
      appLinks.allUriLinkStream.listen((uri) async {
        while (App.mainNavigatorKey == null) {
          await Future.delayed(const Duration(milliseconds: 100));
        }
        handleAppLinks(uri);
      });
    }
    if (supportsWorkmanager) {
      Workmanager().initialize(
        onStart,
      );
    }
    await checkDownloadPath();
    await _checkOldData();

    // 初始化Android平台的firstUse管理器
    if (App.isAndroid) {
      await AndroidFirstUseManager.instance.init();
      await AndroidFirstUseManager.instance.migrateFromSharedPreferences();
    }

    await JsEngine().init();

    try {
      await ComicSource.init();
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "Init", "ComicSource init failed!\n$e$s");
    }

    await Future.wait([
      downloadManager.init(),
      NhentaiNetwork().init(),
      JmNetwork().init(),
      LocalFavoritesManager().init(),
      HistoryManager().init(),
      TranslationStore().init(),
      AppTranslation.init(),
      OpenCC.init(),
    ]);
    CacheManager().setLimitSize(appdata.appSettings.cacheLimit);
    PreTranslationTaskManager.instance.resumePendingTasks();

    FollowUpdatesService.initChecker();
  } catch (e, s) {
    LogManager.addLog(
        LogLevel.error, "Init", "App initialization failed!\n$e$s");

    // 尝试基本初始化，确保应用可以启动
    try {
      appdata = Appdata();
      await appdata.readData();
      LogManager.addLog(
          LogLevel.info, "Init", "Basic initialization completed");
    } catch (e2, s2) {
      LogManager.addLog(
          LogLevel.error, "Init", "Basic initialization failed!\n$e2$s2");
    }
  }
}

Future<void> _checkOldData() async {
  try {
    final jmDomainsCount = appdata.appSettings.jmApiDomains.length;
    final jmIndex = int.tryParse(appdata.settings[17]) ?? 0;
    if (jmIndex < 0 || jmIndex >= jmDomainsCount) {
      appdata.settings[17] = '0';
    }
    if (int.parse(appdata.settings[40]) > 40) {
      appdata.settings[40] = '40';
    }
    // 只在设置项58未设置时强制关闭DNS覆写（默认关闭，用户可自行开启）
    if (appdata.settings[58].isEmpty || appdata.settings[58] == '') {
      appdata.settings[58] = '0'; // 强制关闭DNS覆写，用户之后可以自行打开开关
      appdata.writeData(); // 保存设置以确保持久化
    }
    // 禁用iOS原生底部导航栏（设置项90），已移除该开关
    if (appdata.settings.length > 90 && appdata.settings[90] == "1") {
      appdata.settings[90] = "0";
      appdata.writeData();
    }
    appdata.blockingKeyword.removeWhere((value) => value.isEmpty);

    if (io.Directory("${App.dataPath}/comic_source/cookies/").existsSync() ||
        io.Directory("${App.dataPath}/eh_cookies").existsSync() ||
        io.Directory("${App.dataPath}/comic_source/cookies").existsSync()) {
      // cookies, old version use package cookie_jar
      final cookieJars = [
        PersistCookieJar(storage: FileStorage("${App.dataPath}/cookies")),
        PersistCookieJar(storage: FileStorage("${App.dataPath}/eh_cookies")),
        PersistCookieJar(
            storage: FileStorage("${App.dataPath}/comic_source/cookies/"))
      ];
      var cookies = <io.Cookie>[];
      for (var cookie in (await cookieJars[0]
          .loadForRequest(Uri.parse("https://nhentai.net")))) {
        cookie.domain ??= ".nhentai.net";
        cookies.add(cookie);
      }
      for (var cookie in (await cookieJars[1]
          .loadForRequest(Uri.parse("https://e-hentai.org")))) {
        cookie.domain ??= ".e-hentai.org";
        cookies.add(cookie);
      }
      for (var cookie in (await cookieJars[1]
          .loadForRequest(Uri.parse("https://exhentai.org")))) {
        cookie.domain ??= ".exhentai.org";
        cookies.add(cookie);
      }
      try {
        for (var file in io.Directory("${App.dataPath}/comic_source/cookies/")
            .listSync()) {
          var domain = file.path.split(io.Platform.pathSeparator).last;
          if (domain == '.domains' || domain == '.index') {
            continue;
          }
          if (domain.startsWith('.')) {
            domain = domain.substring(1);
          }
          for (var cookie in (await cookieJars[2]
              .loadForRequest(Uri.parse("https://$domain")))) {
            cookie.domain ??= ".$domain";
            cookies.add(cookie);
          }
        }
      } finally {}
      if (io.Directory("${App.dataPath}/cookies").existsSync()) {
        io.Directory("${App.dataPath}/cookies").deleteSync(recursive: true);
      }
      if (io.Directory("${App.dataPath}/eh_cookies").existsSync()) {
        io.Directory("${App.dataPath}/eh_cookies").deleteSync(recursive: true);
      }
      if (io.Directory("${App.dataPath}/comic_source/cookies").existsSync()) {
        io.Directory("${App.dataPath}/comic_source/cookies")
            .deleteSync(recursive: true);
      }
    }

    if (io.File("${App.dataPath}/cache.json").existsSync()) {
      io.File("${App.dataPath}/cache.json").deleteIgnoreError();
    }
    if (io.Directory("${App.cachePath}/imageCache").existsSync()) {
      io.Directory("${App.cachePath}/imageCache")
          .deleteIgnoreError(recursive: true);
    }
    if (io.Directory("${App.cachePath}/cachedNetwork").existsSync()) {
      io.Directory("${App.cachePath}/cachedNetwork")
          .deleteIgnoreError(recursive: true);
    }
    await _checkAccountData();
  } catch (e, s) {
    LogManager.addLog(LogLevel.error, "Init", "Check old data failed!\n$e$s");
  }
}

Future<void> _checkAccountData() async {
  var s = await SharedPreferences.getInstance();
  if (s.getString('picacgAccount') != null) {
    var account = s.getString('picacgAccount');
    var pwd = s.getString('picacgPassword');
    var token = s.getString('token');
    picacg.data['account'] = [account, pwd];
    picacg.data['token'] = token;
    picacg.data['user'] = Profile(
      s.getString("userId") ?? "",
      s.getString("userAvatar") ?? '',
      s.getString("userEmail") ?? "",
      s.getInt("userExp") ?? 0,
      s.getInt("userLevel") ?? 0,
      s.getString("userName") ?? "",
      s.getString("userTitle") ?? "",
      false,
      '',
      '',
    ).toJson();
    picacg.data['appChannel'] = s.getString("appChannel") ?? "3";
    picacg.data['imageQuality'] = s.getString('image') ?? "original";
    await picacg.saveData();
    await s.remove('picacgAccount');
  }
  if (s.getString("jmName") != null) {
    var account = s.getString('jmName');
    var pwd = s.getString('jmPwd');
    jm.data['account'] = [account, pwd];
    jm.data['name'] = account;
    await s.remove("jmName");
    await jm.saveData();
  }
  if (s.getString("ehAccount") != null) {
    ehentai.data['account'] = 'ok';
    ehentai.data['name'] = s.getString("ehAccount")!;
    await s.remove("ehAccount");
    await ehentai.saveData();
  }
  if (s.getString('htName') != null) {
    var account = s.getString('htName');
    var pwd = s.getString('htPwd');
    htManga.data['account'] = [account, pwd];
    htManga.data['name'] = account;
    await s.remove('htName');
    await htManga.saveData();
  }
  NhentaiNetwork().init();
  if (NhentaiNetwork().logged) {
    nhentai.data['account'] = 'ok';
    await nhentai.saveData();
  }
}
