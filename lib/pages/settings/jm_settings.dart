part of pica_settings;

class SetJmComicsOrderController extends StateController {
  int settingsOrder;
  SetJmComicsOrderController(this.settingsOrder);
  late String value = appdata.settings[settingsOrder];

  void set(String v) {
    value = v;
    appdata.settings[settingsOrder] = v;
    appdata.writeData();
    App.globalBack();
  }
}

class JmSettings extends StatefulWidget {
  const JmSettings(this.popUp, {Key? key}) : super(key: key);
  final bool popUp;
  static final _checkInRevision = ValueNotifier<int>(0);
  static final _domainRevision = ValueNotifier<int>(0);

  @override
  State<JmSettings> createState() => _JmSettingsState();

  static const builtInApiDomains = JmNetwork.builtInApiDomains;
  static const builtInWebDomains = JmNetwork.builtInDomains;

  static Future<void> syncJsSourceDomains() async {
    try {
      final hosts = JmNetwork.domains
          .map(JmNetwork.extractHost)
          .where((e) => e.isNotEmpty)
          .toList();
      final encoded = jsonEncode(hosts);
      await JsEngine().runCode("""
        (function() {
          var temp = ComicSource.sources.jm;
          if (temp && typeof temp.constructor !== 'undefined') {
            temp.constructor.fallbackServers = $encoded;
            temp.constructor.apiDomains = $encoded;
          }
        })()
      """);
    } catch (_) {
      // JS JM source may not be installed/loaded.
    }
  }

  static Future<void> _applySelectedWebDomain(String selectedRaw) async {
    final selected = JmNetwork.normalizeDomain(selectedRaw);
    if (selected.isEmpty) return;
    appdata.settings[56] = selected;
    await appdata.updateSettings();
    _domainRevision.value++;
  }

  static Future<void> _applySelectedApiDomain(
    String selectedRaw,
    List<String> availableDomains,
  ) async {
    final selected = JmNetwork.normalizeDomain(selectedRaw);
    if (selected.isEmpty) return;

    final merged = <String>[];
    final seen = <String>{};
    for (final d in [
      ...JmNetwork.builtInApiDomains,
      ...availableDomains,
      selected,
    ]) {
      final normalized = JmNetwork.normalizeDomain(d);
      if (normalized.isNotEmpty &&
          !JmNetwork.isLikelyWebOnlyDomain(normalized) &&
          seen.add(normalized)) {
        merged.add(normalized);
      }
    }

    final index = merged.indexOf(selected);
    appdata.appSettings.jmApiDomains = merged;
    appdata.settings[17] = (index >= 0 ? index : 0).toString();
    await appdata.updateSettings();
    _domainRevision.value++;
    await syncJsSourceDomains();
    if (jm.isLogin) {
      unawaited(JmNetwork().loginFromAppdata());
    }
  }

  static Future<String?> showWebDomainSelector(
    BuildContext context, {
    bool fetchLatest = true,
  }) async {
    JmDomainList? remoteList;
    if (fetchLatest) {
      final loading = showLoadingDialog(context);
      final res = await JmNetwork().fetchDomainListFromGitHub();
      loading.close();
      if (res.error) {
        showToast(message: "${"更新失败".tl}: ${res.errorMessage}");
      } else {
        remoteList = res.data;
        // Also refresh API domains quietly if manifest contains them.
        if (remoteList.apiDomains.isNotEmpty) {
          final currentApi = JmNetwork().baseUrl;
          final merged = <String>{
            ...remoteList.apiDomains.map(JmNetwork.normalizeDomain),
            ...JmNetwork.domains.map(JmNetwork.normalizeDomain),
          }.where((d) => d.isNotEmpty && !JmNetwork.isLikelyWebOnlyDomain(d)).toList();
          appdata.appSettings.jmApiDomains = merged;
          final idx = merged.indexWhere((d) =>
              JmNetwork.extractHost(d) == JmNetwork.extractHost(currentApi));
          appdata.settings[17] = (idx >= 0 ? idx : 0).toString();
          await appdata.updateSettings();
          _domainRevision.value++;
          await syncJsSourceDomains();
        }
      }
    }

    if (!context.mounted) return null;

    final currentNormalized = JmNetwork.webDomain;
    final builtIn = List<String>.from(JmNetwork.builtInDomains);
    final groups = remoteList?.groups ?? const <JmDomainGroup>[];

    Widget buildSectionHeader(String title) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
      );
    }

    final choose = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) {
        return ContentDialog(
          title: "访问域名 (网页端)".tl,
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 440),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (remoteList?.updatedAt != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          "清单更新: ${remoteList!.updatedAt}",
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(dialogContext)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  buildSectionHeader("内置域名".tl),
                  for (final domain in builtIn)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        JmNetwork.normalizeDomain(domain) == currentNormalized
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 18,
                      ),
                      title: _JmDomainOptionRow(
                        domain,
                        key: ValueKey("JM:web:builtin:$domain"),
                      ),
                      onTap: () => Navigator.of(dialogContext).pop(domain),
                    ),
                  for (final group in groups) ...[
                    buildSectionHeader(group.label),
                    for (final domain in group.domains)
                      ListTile(
                        dense: true,
                        leading: Icon(
                          JmNetwork.normalizeDomain(domain) == currentNormalized
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          size: 18,
                        ),
                        title: _JmDomainOptionRow(
                          domain,
                          key: ValueKey("JM:web:${group.key}:$domain"),
                        ),
                        onTap: () => Navigator.of(dialogContext).pop(domain),
                      ),
                  ],
                  const Divider(height: 8),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.edit_outlined, size: 18),
                    title: Text("手动输入".tl),
                    onTap: () async {
                      final input = await _manualInputDomain(
                        dialogContext,
                        initialValue: currentNormalized,
                        hintText: "https://18comic.vip",
                      );
                      if (dialogContext.mounted && input != null) {
                        Navigator.of(dialogContext).pop(input);
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(null),
              child: Text("取消".tl),
            ),
          ],
        );
      },
    );

    if (choose == null || choose.trim().isEmpty) {
      return null;
    }

    final normalized = JmNetwork.normalizeDomain(choose);
    if (!normalized.isURL) {
      showToast(message: "Invalid URL");
      return null;
    }
    await _applySelectedWebDomain(normalized);
    return normalized;
  }

  static Future<String?> showDomainSelector(
    BuildContext context, {
    bool fetchLatest = true,
  }) async {
    JmDomainList? remoteList;
    if (fetchLatest) {
      final loading = showLoadingDialog(context);
      final res = await JmNetwork().fetchDomainListFromGitHub();
      loading.close();
      if (res.error) {
        showToast(message: "${"更新失败".tl}: ${res.errorMessage}");
      } else {
        remoteList = res.data;
        if (remoteList.apiDomains.isNotEmpty) {
          final currentApi = JmNetwork().baseUrl;
          final merged = <String>{
            ...remoteList.apiDomains.map(JmNetwork.normalizeDomain),
            ...JmNetwork.domains.map(JmNetwork.normalizeDomain),
          }.where((d) => d.isNotEmpty && !JmNetwork.isLikelyWebOnlyDomain(d)).toList();
          appdata.appSettings.jmApiDomains = merged;
          final idx = merged.indexWhere((d) =>
              JmNetwork.extractHost(d) == JmNetwork.extractHost(currentApi));
          appdata.settings[17] = (idx >= 0 ? idx : 0).toString();
          await appdata.updateSettings();
          _domainRevision.value++;
          await syncJsSourceDomains();
        }
      }
    }

    if (!context.mounted) return null;

    final currentNormalized = JmNetwork.normalizeDomain(JmNetwork().baseUrl);
    final apiDomains = <String>[];
    final seen = <String>{};
    for (final d in [
      ...JmNetwork.builtInApiDomains,
      ...(remoteList?.apiDomains ?? const <String>[]),
      ...JmNetwork.domains,
    ]) {
      final n = JmNetwork.normalizeDomain(d);
      if (n.isNotEmpty &&
          !JmNetwork.isLikelyWebOnlyDomain(n) &&
          seen.add(n)) {
        apiDomains.add(n);
      }
    }

    final choose = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) {
        return ContentDialog(
          title: "API域名 (客户端接口)".tl,
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 400),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        "仅用于客户端 JSON API（浏览/登录/签到）；网页域名请在“访问域名 (网页端)”中切换。"
                            .tl,
                        style: TextStyle(
                          fontSize: 11,
                          color: Theme.of(dialogContext)
                              .colorScheme
                              .onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  for (final domain in apiDomains)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        JmNetwork.normalizeDomain(domain) == currentNormalized
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 18,
                      ),
                      title: _JmDomainOptionRow(
                        domain,
                        key: ValueKey("JM:api:$domain"),
                        probeApi: true,
                      ),
                      onTap: () => Navigator.of(dialogContext).pop(domain),
                    ),
                  const Divider(height: 8),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.edit_outlined, size: 18),
                    title: Text("手动输入".tl),
                    onTap: () async {
                      final input = await _manualInputDomain(
                        dialogContext,
                        initialValue: currentNormalized,
                        hintText: "https://www.cdngwc.cc",
                      );
                      if (dialogContext.mounted && input != null) {
                        Navigator.of(dialogContext).pop(input);
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(null),
              child: Text("取消".tl),
            ),
          ],
        );
      },
    );

    if (choose == null || choose.trim().isEmpty) {
      return null;
    }

    final normalized = JmNetwork.normalizeDomain(choose);
    if (!normalized.isURL) {
      showToast(message: "Invalid URL");
      return null;
    }
    if (JmNetwork.isLikelyWebOnlyDomain(normalized)) {
      showToast(message: "该域名为网页端域名，不支持客户端 API，已保存到“访问域名 (网页端)”".tl);
      await _applySelectedWebDomain(normalized);
      return null;
    }
    await _applySelectedApiDomain(normalized, apiDomains);
    return normalized;
  }

  static Future<String?> _manualInputDomain(
    BuildContext context, {
    required String initialValue,
    required String hintText,
  }) async {
    String? result;
    await showInputDialog(
      context: context,
      title: "手动输入域名".tl,
      hintText: hintText,
      initialValue: initialValue,
      onConfirm: (value) {
        result = value.trim();
        return null;
      },
    );
    return result;
  }

  static void updateApiDomains([bool showLoading = false]) async {
    final context = App.globalContext;
    if (context == null) return;
    await showDomainSelector(context, fetchLatest: true);
  }

  static bool _dailyCheckInRunning = false;

  static Future<void> daily([bool showLoading = false]) async {
    if (_dailyCheckInRunning) return;
    final isLogged = jm.isLogin || (ComicSource.find('jm')?.isLogin ?? false);
    if (!isLogged) {
      if (showLoading) {
        showToast(message: "未登录".tl);
      }
      return;
    }
    if (jm.data['id'] == null && jm.data['uid'] != null) {
      jm.data['id'] = jm.data['uid'];
    }
    final now = DateTime.now();
    final today = "${now.year}/${now.month}/${now.day}";
    if (!showLoading && jm.data['lastCheckInDate'] == today) {
      return;
    }
    _dailyCheckInRunning = true;
    try {
      final context = App.globalContext;
      var controller =
          showLoading && context != null ? showLoadingDialog(context) : null;
      try {
        var res = await JmNetwork().dailyChk();
        controller?.close();
        var title = res.success ? "签到成功".tl : "签到失败".tl;
        var msg =
            res.success ? "${res.subData}".tl : (res.errorMessage ?? "Error");
        if (showLoading) {
          final liveContext = App.globalContext;
          if (liveContext != null && liveContext.mounted) {
            showDialogMessage(liveContext, title, msg);
          } else {
            showToast(message: "$title: $msg");
          }
        } else {
          LogManager.addLog(
            res.success ? LogLevel.info : LogLevel.warning,
            "Network",
            "$title: $msg",
          );
        }
      } finally {
        controller?.close();
      }
    } finally {
      _dailyCheckInRunning = false;
    }
  }

  static Future<void> updateAppVersionCode() async {
    var res = await JmNetwork().getAppVersionCode();
    if (!res.error) {
      appdata.settings[89] = res.data;
      appdata.updateSettings();
    }
  }
}

class _JmSettingsState extends State<JmSettings> {
  bool autoSelectStream = appdata.settings[15] == "1";
  bool autoCheckIn = appdata.settings[88] == "1";

  @override
  void initState() {
    super.initState();
    JmSettings._checkInRevision.addListener(_syncCheckIn);
    JmSettings._domainRevision.addListener(_syncDomain);
  }

  void _syncCheckIn() {
    if (mounted) {
      setState(() => autoCheckIn = appdata.settings[88] == "1");
    }
  }

  void _syncDomain() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    JmSettings._checkInRevision.removeListener(_syncCheckIn);
    JmSettings._domainRevision.removeListener(_syncDomain);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ListTile(
          title: Text("禁漫天堂".tl),
        ),
        ListTile(
          leading: const Icon(Icons.track_changes),
          title: Text("自动选择API域名".tl),
          subtitle: Text("登录时自动测速选择可用API域名".tl),
          trailing: AdaptiveSwitch(
            value: autoSelectStream,
            onChanged: (b) {
              b ? appdata.settings[15] = "1" : appdata.settings[15] = "0";
              setState(() {
                autoSelectStream = b;
              });
              appdata.updateSettings();
              if (autoSelectStream) JmNetwork().loginFromAppdata();
            },
          ),
        ),
        ListTile(
          leading: const Icon(Icons.dns),
          title: Text("API域名".tl),
          subtitle: Text(JmNetwork().baseUrl),
          onTap: () => JmSettings.showDomainSelector(context, fetchLatest: true),
          trailing: const Icon(Icons.arrow_right),
        ),
        ListTile(
          leading: const Icon(Icons.language),
          title: Text("访问域名 (网页端)".tl),
          subtitle: Text(JmNetwork.webDomain),
          onTap: () =>
              JmSettings.showWebDomainSelector(context, fetchLatest: true),
          trailing: const Icon(Icons.arrow_right),
        ),
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: Text("图片分流".tl),
          trailing: components.Select(
            initialValue: int.parse(appdata.appSettings.jmImgUrlIndex),
            values: [
              "分流1".tl,
              "分流2".tl,
              "分流3".tl,
              "分流4".tl,
            ],
            onChange: (i) {
              appdata.settings[37] = i.toString();
              appdata.updateSettings();
              if (jm.isLogin) JmNetwork().updateImgUrl(i + 1);
            },
          ),
        ),
        ListTile(
          leading: const Icon(Icons.favorite_border),
          title: Text("收藏夹漫画排序模式".tl),
          trailing: components.Select(
            initialValue: int.parse(appdata.settings[42]),
            width: App.locale.languageCode == "en" ? 130 : 120,
            values: [
              "最新收藏".tl,
              "最新更新".tl,
            ],
            onChange: (i) {
              appdata.settings[42] = i.toString();
              appdata.updateSettings();
            },
          ),
        ),
        ListTile(
          leading: const Icon(Icons.today),
          title: Text("每日自动签到".tl),
          subtitle: Text("勾选启用".tl),
          trailing: AdaptiveSwitch(
            value: autoCheckIn,
            onChanged: (b) {
              b ? appdata.settings[88] = "1" : appdata.settings[88] = "0";
              setState(() {
                autoCheckIn = b;
              });
              appdata.updateSettings();
              JmSettings._checkInRevision.value++;
              if (autoCheckIn && jm.isLogin) JmSettings.daily(false);
            },
          ),
        ),
        ListTile(
          leading: const Icon(Icons.check_circle_outline),
          title: Text("手动签到".tl),
          onTap: () => JmSettings.daily(true),
          trailing: const Icon(Icons.arrow_right),
        ),
      ],
    );
  }
}

class _JmDomainOptionRow extends StatefulWidget {
  final String value;
  final bool probeApi;

  const _JmDomainOptionRow(this.value, {Key? key, this.probeApi = false})
      : super(key: key);

  @override
  State<_JmDomainOptionRow> createState() => _JmDomainOptionRowState();
}

class _JmDomainOptionRowState extends State<_JmDomainOptionRow> {
  late Future<int> _future;

  @override
  void initState() {
    super.initState();
    _future = _ping(widget.value);
  }

  Future<int> _ping(String raw) async {
    try {
      if (widget.probeApi) {
        return await JmNetwork.probeApiDomain(raw);
      }
      final url = JmNetwork.normalizeDomain(raw);
      final stopwatch = Stopwatch()..start();
      await Dio()
          .head(url, options: Options(validateStatus: (_) => true))
          .timeout(const Duration(seconds: 3));
      stopwatch.stop();
      return stopwatch.elapsedMilliseconds;
    } catch (_) {
      return 9999;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            widget.value,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        FutureBuilder<int>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return _PingStatus("测速中".tl, Colors.blue);
            }
            if (snapshot.hasError) {
              return _PingStatus("失败".tl, Colors.red);
            }
            final ping = snapshot.requireData;
            if (ping == 9999) {
              return _PingStatus("不可用".tl, Colors.red);
            }
            if (ping <= 300) {
              return _PingStatus("${ping}ms", Colors.green);
            }
            if (ping <= 800) {
              return _PingStatus("${ping}ms", Colors.orange);
            }
            return _PingStatus("${ping}ms", Colors.red);
          },
        ),
      ],
    );
  }
}
