import 'dart:async';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flex_seed_scheme/flex_seed_scheme.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:pica_comic/bean/dialog/dialog_helper.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/components/window_frame.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/app_page_route.dart';
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/image_enhance_shader.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/foundation/platform_utils.dart';
import 'package:pica_comic/init.dart';
import 'package:pica_comic/network/http_client.dart';
import 'package:pica_comic/pages/auth_page.dart';
import 'package:pica_comic/pages/main_page.dart';
import 'package:pica_comic/pages/welcome_page.dart';
import 'package:pica_comic/utils/block_screenshot.dart';
import 'package:pica_comic/utils/mouse_listener.dart';
import 'package:pica_comic/utils/ohos_device_info.dart';
import 'package:pica_comic/utils/android_widget.dart';
import 'package:pica_comic/utils/ohos_widget.dart';
import 'package:pica_comic/utils/android_first_use_manager.dart';
import 'package:pica_comic/utils/tags_translation.dart';
import 'package:window_manager/window_manager.dart';

import 'components/components.dart';
import 'network/webdav.dart';

void main(List<String> args) {
  if (runWebViewTitleBarWidget(args)) {
    return;
  }
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await ImageEnhanceShader.instance.preload();
    await LiquidGlassWidgets.initialize();
    await init();
    FlutterError.onError = (details) {
      LogManager.addLog(LogLevel.error, "Unhandled Exception",
          "${details.exception}\n${details.stack}");
    };

    setNetworkProxy();
    String? initialWidgetAction;
    if (PlatformUtils.isOhos) {
      await OhosWidgetService.instance.initialize();
      unawaited(HistoryManager().syncOhosWidgetHistory());
      initialWidgetAction = OhosWidgetService.instance.takePendingAction();
    } else if (App.isAndroid) {
      await AndroidWidgetService.instance.initialize();
      unawaited(HistoryManager().syncOhosWidgetHistory());
      initialWidgetAction = AndroidWidgetService.instance.takePendingAction();
    }
    runApp(MyApp(initialWidgetAction: initialWidgetAction));
    if (App.isDesktop) {
      await windowManager.ensureInitialized();
      windowManager.waitUntilReadyToShow().then((_) async {
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: App.isMacOS,
        );
        if (App.isLinux) {
          await windowManager.setBackgroundColor(Colors.transparent);
        }
        await windowManager.setMinimumSize(const Size(500, 600));
        if (!App.isLinux) {
          // https://github.com/leanflutter/window_manager/issues/460
          var placement = await WindowPlacement.loadFromFile();
          await placement.applyToWindow();
          await windowManager.show();
          WindowPlacement.loop();
        }
      });
    }
  }, (error, stack) {
    LogManager.addLog(LogLevel.error, "Unhandled Exception", "$error\n$stack");
  });
}

class _CustomScrollBehavior extends MaterialScrollBehavior {
  const _CustomScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.initialWidgetAction});

  static void Function()? updater;

  final String? initialWidgetAction;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  DateTime time = DateTime.fromMillisecondsSinceEpoch(0);

  bool forceRebuild = false;

  bool get enableLiquidGlassUi =>
      appdata.settings.length > 103 && appdata.settings[103] == "1";

  OverlayEntry? hideContentOverlay;
  late String? _initialWidgetAction;

  void hideContent() {
    if (hideContentOverlay != null) return;
    hideContentOverlay = OverlayEntry(
        builder: (context) => Container(
              width: MediaQuery.of(context).size.width,
              height: MediaQuery.of(context).size.width,
              color: Theme.of(context).colorScheme.surface,
            ));
    OverlayWidget.addOverlay(hideContentOverlay!);
  }

  void showContent() {
    hideContentOverlay = null;
    OverlayWidget.removeAll();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 安全检查settings数组
    bool enableAuth = false;
    try {
      enableAuth =
          appdata.settings.length > 13 ? appdata.settings[13] == "1" : false;
    } catch (e) {
      LogManager.addLog(LogLevel.error, "MyApp.didChangeAppLifecycleState",
          "Error checking auth settings: $e");
      enableAuth = false;
    }

    if (App.isAndroid) {
      try {
        bool highRefreshRate =
            appdata.settings.length > 38 ? appdata.settings[38] == "1" : false;
        if (highRefreshRate) {
          FlutterDisplayMode.setHighRefreshRate();
        }
      } catch (e) {
        LogManager.addLog(LogLevel.error, "MyApp.didChangeAppLifecycleState",
            "Error checking refresh rate settings: $e");
      }
    }

    setNetworkProxy();
    scheduleMicrotask(() {
      if (state == AppLifecycleState.hidden && enableAuth) {
        if (!AuthPage.lock && enableAuth) {
          AuthPage.initial = false;
          AuthPage.lock = true;
          App.to(App.globalContext!, () => const AuthPage());
        }
      }

      if (state == AppLifecycleState.inactive && enableAuth) {
        hideContent();
      } else if (state == AppLifecycleState.resumed) {
        showContent();
        Future.delayed(const Duration(milliseconds: 200), checkClipboard);
      }

      // 切到后台 / 隐藏时把攒着的改动发出去。
      //
      // 上传有 20 秒防抖窗口，移动端进程随时可能被系统回收 —— 不在这里
      // 主动 flush，用户「加完收藏立刻切走」的改动就要等到下次打开 App
      // 有别的操作才同步。detached 也带上，尽最后一点努力。
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden ||
          state == AppLifecycleState.detached) {
        Webdav.flushPendingUpload();
      }

      if (DateTime.now().millisecondsSinceEpoch - time.millisecondsSinceEpoch >
          7200000) {
        Webdav.syncData();
        time = DateTime.now();
      }
    });
  }

  @override
  void initState() {
    _initialWidgetAction = widget.initialWidgetAction;
    MyApp.updater = () => setState(() => forceRebuild = true);
    time = DateTime.now();
    TagsTranslation.readData();

    // 安全检查Android高刷新率设置
    if (App.isAndroid) {
      try {
        bool highRefreshRate =
            appdata.settings.length > 38 ? appdata.settings[38] == "1" : false;
        if (highRefreshRate) {
          FlutterDisplayMode.setHighRefreshRate();
        }
      } catch (e) {
        LogManager.addLog(LogLevel.error, "MyApp.initState",
            "Error setting high refresh rate: $e");
      }
    }

    listenMouseSideButtonToBack();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (App.isAndroid || App.isIOS) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft, 
        DeviceOrientation.landscapeRight, 
      ]);
    } else if (OhosDeviceInfoBridge.shouldLockAppPortrait) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    } else if (PlatformUtils.isOhos) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    WidgetsBinding.instance.addObserver(this);
    notifications.init();

    // 安全检查截图阻止设置
    try {
      bool shouldBlockScreenshot =
          appdata.settings.length > 12 ? appdata.settings[12] == "1" : false;
      if (shouldBlockScreenshot) {
        blockScreenshot();
      }
    } catch (e) {
      LogManager.addLog(LogLevel.error, "MyApp.initState",
          "Error setting screenshot block: $e");
    }

    if (App.isIOS) {
      PaintingBinding.instance.imageCache.maximumSizeBytes = 200 * 1024 * 1024;
    } else {
      PaintingBinding.instance.imageCache.maximumSizeBytes = 200 * 1024 * 1024;
    }
    super.initState();
  }

  Widget _buildRootPage() {
    return FutureBuilder<bool>(
      future: _checkFirstUse(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(
              child: CircularProgressIndicator(),
            ),
          );
        } else if (snapshot.hasError) {
          LogManager.addLog(LogLevel.error, "MyApp.onGenerateRoute",
              "Error checking firstUse: ${snapshot.error}");
          return const WelcomePage();
        } else {
          bool isFirstUse = snapshot.data ?? true;
          final initialWidgetAction = _initialWidgetAction;
          _initialWidgetAction = null;
          return isFirstUse
              ? const WelcomePage()
              : (appdata.settings[13] == "1"
                  ? const AuthPage()
                  : MainPage(initialWidgetAction: initialWidgetAction));
        }
      },
    );
  }

  List<Route<dynamic>> _buildInitialRoutes(String initialRouteName) {
    final routes = <Route<dynamic>>[
      AppPageRoute(
        builder: (context) => _buildRootPage(),
        settings: const RouteSettings(name: '/'),
        isRootRoute: true,
      ),
    ];

    return routes;
  }

  @override
  void didChangePlatformBrightness() {
    setState(() {});
  }

  (ColorScheme, ColorScheme) _generateColorSchemes(
      ColorScheme? light, ColorScheme? dark) {
    Color? color;

    // 安全检查主题设置
    try {
      int themeIndex =
          appdata.settings.length > 27 ? int.parse(appdata.settings[27]) : 0;
      if (themeIndex != 0) {
        color = colors[themeIndex - 1];
      } else {
        color = light?.primary ?? Colors.blueAccent;
      }
    } catch (e) {
      LogManager.addLog(LogLevel.error, "MyApp._generateColorSchemes",
          "Error getting theme color: $e");
      color = light?.primary ?? Colors.blueAccent;
    }

    // 使用与venera一致的flex_seed_scheme配色方案
    final lightScheme = SeedColorScheme.fromSeeds(
      primaryKey: color,
      brightness: Brightness.light,
      tones: FlexTones.vividBackground(Brightness.light),
    );
    final darkScheme = SeedColorScheme.fromSeeds(
      primaryKey: color,
      brightness: Brightness.dark,
      tones: FlexTones.vividBackground(Brightness.dark),
    );

    // 安全检查纯黑色模式设置
    try {
      bool pureBlackMode =
          appdata.settings.length > 84 ? appdata.settings[84] == "1" : false;
      if (pureBlackMode) {
        final modifiedDarkScheme =
            darkScheme.copyWith(surface: Colors.black).harmonized();
        return (lightScheme, modifiedDarkScheme);
      }
    } catch (e) {
      LogManager.addLog(LogLevel.error, "MyApp._generateColorSchemes",
          "Error checking pure black mode: $e");
    }

    return (lightScheme, darkScheme);
  }

  // 获取字体配置（与venera一致，支持自定义字体覆盖）
  (String?, List<String>?) _getFontConfig() {
    // 检查是否有自定义字体设置
    if (appdata.settings.length > 95 && appdata.settings[95].isNotEmpty) {
      return (appdata.settings[95], null);
    }

    String? font;
    List<String>? fallback;
    if (App.isLinux || App.isWindows) {
      font = 'Noto Sans CJK';
      fallback = [
        'Segoe UI',
        'Noto Sans SC',
        'Noto Sans TC',
        'Noto Sans JP',
        'Noto Sans KR',
        'DejaVu Sans',
        'Arial',
        'sans-serif',
      ];
    } else if (App.isMacOS) {
      font = 'PingFang SC';
      fallback = [
        'Heiti SC',
        'STHeiti',
        'Noto Sans SC',
        'Noto Sans TC',
        'Noto Sans JP',
        'Noto Sans KR',
        'Arial',
        'sans-serif',
      ];
    }
    return (font, fallback);
  }

  // 异步检查firstUse[3]的值
  Future<bool> _checkFirstUse() async {
    try {
      // 在Android平台上使用AndroidFirstUseManager
      if (App.isAndroid) {
        return await AndroidFirstUseManager.isFirstUse();
      }
      // 确保数据已经加载
      await appdata.readData();
      // 检查firstUse[3]的值
      return appdata.firstUse.length > 3 ? appdata.firstUse[3] != "1" : true;
    } catch (e) {
      LogManager.addLog(LogLevel.error, "MyApp._checkFirstUse",
          "Error checking firstUse: $e");
      return true; // 发生错误时，显示欢迎页面
    }
  }

  @override
  Widget build(BuildContext context) {
    if (forceRebuild) {
      forceRebuild = false;
      void rebuild(Element el) {
        el.markNeedsBuild();
        el.visitChildren(rebuild);
      }

      (context as Element).visitChildren(rebuild);
    }

    // Fluent UI(91) 与液态玻璃导航栏(103) 互斥，两者同时为 1 属于非法状态。
    //
    // 旧逻辑把**两个都清零**，这在多设备同步场景下是有害的：用户明明想要
    // 液态玻璃底栏，却因为另一台开了 Fluent UI，同步过来后两个一起被清掉，
    // 表现为「底栏设置同步失败 / 原来的底栏被覆盖」。
    //
    // 按 UI 里的既有取舍（开液态玻璃会自动关 Fluent UI，见 settings_page.dart），
    // 保留 103、只回退 91 才是符合用户预期的方向。
    if (appdata.settings.length > 91 &&
        appdata.settings[91] == "1" &&
        appdata.settings.length > 103 &&
        appdata.settings[103] == "1") {
      appdata.settings[91] = "0";
      appdata.updateSettings();
    }
    return DynamicColorBuilder(builder: (light, dark) {
      var (lightColor, darkColor) = _generateColorSchemes(light, dark);
      if (PlatformUtils.isOhos) {
        unawaited(OhosWidgetService.instance.updateThemeColors(
          lightScheme: lightColor,
          darkScheme: darkColor,
          themeMode: appdata.appSettings.darkMode,
        ));
      }
      if (appdata.settings.length > 91 && appdata.settings[91] == "1") {
        Widget app = fluent.FluentApp(
          title: 'Pica Comic',
          debugShowCheckedModeBanner: false,
          navigatorKey: App.navigatorKey,
          navigatorObservers: [KazumiDialog.observer],
          theme: fluent.FluentThemeData(
            accentColor: fluent.AccentColor('normal', {
              'normal': lightColor.primary,
              'dark': lightColor.primary,
              'light': lightColor.primary,
              'darker': lightColor.primary,
              'lighter': lightColor.primary,
              'darkest': lightColor.primary,
              'lightest': lightColor.primary,
            }),
            brightness: fluent.Brightness.light,
            fontFamily: _getFontConfig().$1,
          ),
          darkTheme: fluent.FluentThemeData(
            accentColor: fluent.AccentColor('normal', {
              'normal': darkColor.primary,
              'dark': darkColor.primary,
              'light': darkColor.primary,
              'darker': darkColor.primary,
              'lighter': darkColor.primary,
              'darkest': darkColor.primary,
              'lightest': darkColor.primary,
            }),
            brightness: fluent.Brightness.dark,
            fontFamily: _getFontConfig().$1,
          ),
          themeMode: appdata.appSettings.darkMode == 2
              ? fluent.ThemeMode.dark
              : appdata.appSettings.darkMode == 1
                  ? fluent.ThemeMode.light
                  : fluent.ThemeMode.system,
          scrollBehavior: const _CustomScrollBehavior(),
          onGenerateInitialRoutes: _buildInitialRoutes,
          onGenerateRoute: (settings) => AppPageRoute(
            builder: (context) => _buildRootPage(),
          ),
          localizationsDelegates: const [
            fluent.FluentLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('zh', 'CN'),
            Locale('zh', 'TW'),
            Locale('en', 'US')
          ],
          builder: (context, widget) {
            ErrorWidget.builder = (details) {
              LogManager.addLog(LogLevel.error, "Unhandled Exception",
                  "${details.exception}\n${details.stack}");
              return Material(
                child: Center(
                  child: Text(details.exception.toString()),
                ),
              );
            };
            if (widget != null) {
              widget = OverlayWidget(widget);
              if (App.isDesktop) {
                widget = Shortcuts(
                  shortcuts: {
                    LogicalKeySet(LogicalKeyboardKey.escape):
                        VoidCallbackIntent(
                      () {
                        final globalNavigator = App.navigatorKey.currentState;
                        if (globalNavigator != null &&
                            globalNavigator.canPop()) {
                          globalNavigator.maybePop();
                        } else {
                          final mainNavigator =
                              App.mainNavigatorKey?.currentState;
                          if (mainNavigator != null && mainNavigator.canPop()) {
                            mainNavigator.maybePop();
                          }
                        }
                      },
                    ),
                  },
                  child: WindowFrame(widget),
                );
              }
              return Theme(
                  data: ThemeData(
                    colorScheme: fluent.FluentTheme.of(context).brightness ==
                            fluent.Brightness.light
                        ? lightColor
                        : darkColor,
                    useMaterial3: true,
                    fontFamily: _getFontConfig().$1,
                    fontFamilyFallback: _getFontConfig().$2,
                    brightness: fluent.FluentTheme.of(context).brightness ==
                            fluent.Brightness.light
                        ? Brightness.light
                        : Brightness.dark,
                  ),
                  child: _SystemUiProvider(widget));
            }
            throw ('widget is null');
          },
        );
        if (enableLiquidGlassUi) {
          app = LiquidGlassWidgets.wrap(
            child: _GlobalGlassShell(child: app),
          );
        }
        return app;
      }
      Widget app = MaterialApp(
        title: 'Pica Comic',
        debugShowCheckedModeBanner: false,
        navigatorKey: App.navigatorKey,
        navigatorObservers: [KazumiDialog.observer],
        scrollBehavior: const _CustomScrollBehavior(),
        theme: ThemeData(
          colorScheme: lightColor,
          useMaterial3: true,
          fontFamily: _getFontConfig().$1,
          fontFamilyFallback: _getFontConfig().$2,
        ),
        darkTheme: ThemeData(
          colorScheme: darkColor,
          useMaterial3: true,
          fontFamily: _getFontConfig().$1,
          fontFamilyFallback: _getFontConfig().$2,
          brightness: Brightness.dark,
        ),
        themeMode: appdata.appSettings.darkMode == 2
            ? ThemeMode.dark
            : appdata.appSettings.darkMode == 1
                ? ThemeMode.light
                : ThemeMode.system,
        onGenerateInitialRoutes: _buildInitialRoutes,
        onGenerateRoute: (settings) => AppPageRoute(
          builder: (context) => _buildRootPage(),
        ),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [
          Locale('zh', 'CN'),
          Locale('zh', 'TW'),
          Locale('en', 'US')
        ],
        builder: (context, widget) {
          ErrorWidget.builder = (details) {
            LogManager.addLog(LogLevel.error, "Unhandled Exception",
                "${details.exception}\n${details.stack}");
            return Material(
              child: Center(
                child: Text(details.exception.toString()),
              ),
            );
          };
          if (widget != null) {
            widget = OverlayWidget(widget);
            if (App.isDesktop) {
              widget = Shortcuts(
                shortcuts: {
                  LogicalKeySet(LogicalKeyboardKey.escape): VoidCallbackIntent(
                    () {
                      final globalNavigator = App.navigatorKey.currentState;
                      if (globalNavigator != null && globalNavigator.canPop()) {
                        globalNavigator.maybePop();
                      } else {
                        final mainNavigator =
                            App.mainNavigatorKey?.currentState;
                        if (mainNavigator != null && mainNavigator.canPop()) {
                          mainNavigator.maybePop();
                        }
                      }
                    },
                  ),
                },
                child: WindowFrame(widget),
              );
            }
            widget = _SystemUiProvider(widget);
            if (enableLiquidGlassUi) {
              widget = _GlobalGlassShell(child: widget);
            }
            return widget;
          }
          throw ('widget is null');
        },
      );
      if (enableLiquidGlassUi) {
        app = LiquidGlassWidgets.wrap(child: app);
      }
      return app;
    });
  }
}

class _SystemUiProvider extends StatelessWidget {
  const _SystemUiProvider(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    var brightness = Theme.of(context).brightness;
    SystemUiOverlayStyle systemUiStyle;
    if (brightness == Brightness.light) {
      systemUiStyle = SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      );
    } else {
      systemUiStyle = SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      );
    }
    SystemChrome.setSystemUIOverlayStyle(systemUiStyle);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemUiStyle,
      child: child,
    );
  }
}

class _GlobalGlassShell extends StatelessWidget {
  const _GlobalGlassShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    Widget glow({
      required Alignment alignment,
      required double size,
      required Color color,
    }) {
      return Align(
        alignment: alignment,
        child: IgnorePointer(
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  color,
                  color.withValues(alpha: color.a * 0.35),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            isDark ? scheme.surface : Colors.white,
            isDark
                ? scheme.surfaceContainerHighest.withValues(alpha: 0.98)
                : scheme.surfaceContainerLowest.withValues(alpha: 0.96),
            isDark
                ? scheme.surfaceContainer.withValues(alpha: 0.96)
                : scheme.surface.withValues(alpha: 0.98),
          ],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          glow(
            alignment: const Alignment(-1.1, -0.95),
            size: 320,
            color: scheme.primary.withValues(alpha: isDark ? 0.12 : 0.10),
          ),
          glow(
            alignment: const Alignment(1.05, -0.25),
            size: 280,
            color: scheme.secondary.withValues(alpha: isDark ? 0.10 : 0.08),
          ),
          glow(
            alignment: const Alignment(0.9, 1.0),
            size: 260,
            color: scheme.tertiary.withValues(alpha: isDark ? 0.08 : 0.06),
          ),
          if (!isDark)
            ColoredBox(
              color: Colors.white.withValues(alpha: 0.72),
            ),
          GlassBackdropScope(
            child: child,
          ),
        ],
      ),
    );
  }
}
