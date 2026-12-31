part of pica_settings;

void findUpdate(BuildContext context) {
  AutoUpdater().manualCheckForUpdates();
}

class ProxyController extends StateController {
  bool value = appdata.settings[8] == "0";
  late var controller =
      TextEditingController(text: value ? "" : appdata.settings[8]);
}

void setProxy(BuildContext context) {
  if (App.isFluent) {
    fluent.showDialog(
      context: context,
      builder: (dialogContext) {
        return StateBuilder(
            init: ProxyController(),
            builder: (controller) {
              return fluent.ContentDialog(
                title: Text("设置代理".tl),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    fluent.ListTile(
                      title: Text("使用系统代理".tl),
                      trailing: fluent.ToggleSwitch(
                        checked: controller.value,
                        onChanged: (value) {
                          if (value == true) {
                            controller.controller.text = "";
                          }
                          controller.value = !controller.value;
                          controller.update();
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(15, 10, 15, 10),
                      child: fluent.TextBox(
                        readOnly: controller.value,
                        controller: controller.controller,
                        placeholder: controller.value
                              ? "使用系统代理时无法手动设置".tl
                              : "设置代理, 例如127.0.0.1:7890".tl,
                      ),
                    ),
                    if (!controller.value)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 10, 15, 10),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.info_outline,
                              size: 20,
                            ),
                            Text("  ${"留空表示禁用网络代理".tl}")
                          ],
                        ),
                      ),
                  ],
                ),
                actions: [
                  fluent.FilledButton(
                      onPressed: () {
                        if (controller.value) {
                          appdata.settings[8] = "0";
                          appdata.writeData();
                          setNetworkProxy();
                          App.globalBack();
                        } else {
                          appdata.settings[8] = controller.controller.text;
                          appdata.writeData();
                          setNetworkProxy();
                          App.globalBack();
                        }
                      },
                      child: Text("确认".tl)),
                  fluent.Button(
                    onPressed: () => App.globalBack(),
                    child: Text("取消".tl),
                  )
                ],
              );
            });
      });
    return;
  }
  showDialog(
      context: context,
      builder: (dialogContext) {
        return StateBuilder(
            init: ProxyController(),
            builder: (controller) {
              return SimpleDialog(
                title: Text("设置代理".tl),
                children: [
                  const SizedBox(
                    width: 400,
                  ),
                  ListTile(
                    title: Text("使用系统代理".tl),
                    trailing: AdaptiveSwitch(
                      value: controller.value,
                      onChanged: (value) {
                        if (value == true) {
                          controller.controller.text = "";
                        }
                        controller.value = !controller.value;
                        controller.update();
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(15, 10, 15, 10),
                    child: TextField(
                      readOnly: controller.value,
                      controller: controller.controller,
                      decoration: InputDecoration(
                          border: const OutlineInputBorder(),
                          hintText: controller.value
                              ? "使用系统代理时无法手动设置".tl
                              : "设置代理, 例如127.0.0.1:7890".tl),
                    ),
                  ),
                  if (!controller.value)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 10, 15, 10),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.info_outline,
                            size: 20,
                          ),
                          Text("  ${"留空表示禁用网络代理".tl}")
                        ],
                      ),
                    ),
                  Center(
                    child: FilledButton(
                        onPressed: () {
                          if (controller.value) {
                            appdata.settings[8] = "0";
                            appdata.writeData();
                            setNetworkProxy();
                            App.globalBack();
                          } else {
                            appdata.settings[8] = controller.controller.text;
                            appdata.writeData();
                            setNetworkProxy();
                            App.globalBack();
                          }
                        },
                        child: Text("确认".tl)),
                  )
                ],
              );
            });
      });
}

void setDownloadFolder() async {
  if (DownloadManager().downloading.isNotEmpty) {
    showToast(message: "请在下载任务完成后进行操作".tl);
    return;
  }

  if (App.isAndroid) {
    var directories = await getExternalStorageDirectories();
    var paths = List<String>.generate(
        directories?.length ?? 0, (index) => directories?[index].path ?? "");
    var havePermission = await const MethodChannel("pica_comic/settings")
        .invokeMethod("files_check");
    showDialog(
        context: App.globalContext!,
        builder: (context) => SetDownloadFolderDialog(
              paths: paths,
              haveManageFilesPermission: havePermission,
            ));
  } else {
    showDialog(
        context: App.globalContext!,
        builder: (context) => const SetDownloadFolderDialog());
  }
}

class SetDownloadFolderDialog extends StatefulWidget {
  const SetDownloadFolderDialog(
      {this.paths, this.haveManageFilesPermission = false, Key? key})
      : super(key: key);
  final List<String>? paths;
  final bool haveManageFilesPermission;

  @override
  State<SetDownloadFolderDialog> createState() =>
      _SetDownloadFolderDialogState();
}

class _SetDownloadFolderDialogState extends State<SetDownloadFolderDialog> {
  final controller = TextEditingController();
  String current = appdata.settings[22];
  bool transform = true;

  @override
  Widget build(BuildContext context) {
    if (App.isFluent) {
      return fluent.ContentDialog(
        title: Text("设置下载目录".tl),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
                child: fluent.InfoLabel(
                  label: "路径".tl,
                  child: fluent.TextBox(
                    controller: controller,
                    placeholder: "为空表示使用App数据目录".tl,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
                child: fluent.Checkbox(
                  checked: transform,
                  onChanged: (b) => setState(() {
                    transform = b!;
                  }),
                  content: Text("转移数据".tl),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.info_outline,
                      size: 18,
                    ),
                    const SizedBox(
                      width: 4,
                    ),
                    Expanded(
                      child: SizedBox(
                        child: Text("如需还原之前的下载, 将路径填写为下载数据的位置, 并取消勾选转移数据".tl),
                      ),
                    )
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                child: Text("${"现在的路径为".tl}: ${DownloadManager().path}"),
              )
            ],
          ),
        ),
        actions: [
          fluent.Button(
            onPressed: () => Navigator.pop(context),
            child: Text("取消".tl),
          ),
          fluent.FilledButton(
            onPressed: () async {
              if (controller.text == appdata.settings[22]) return;
              var directory = Directory(controller.text);
              if (directory.existsSync() || controller.text == "") {
                var oldPath = appdata.settings[22];
                appdata.settings[22] = controller.text;
                if (transform) {
                  showToast(message: "正在复制文件".tl);
                  await Future.delayed(const Duration(milliseconds: 200));
                }
                var res = await downloadManager.updatePath(controller.text,
                    transform: transform);
                if (res == "ok") {
                  hideAllMessages();
                  if (context.mounted) {
                    context.pop();
                  }
                  showToast(message: "更新成功".tl);
                  appdata.updateSettings();
                } else {
                  appdata.settings[22] = oldPath;
                  showToast(message: res);
                }
              } else {
                showToast(message: "目录不存在".tl);
              }
            },
            child: Text("提交".tl),
          ),
        ],
      );
    }
    return ContentDialog(
      title: "设置下载目录".tl,
      content: SizedBox(
        width: 400,
        child: (App.isDesktop || widget.haveManageFilesPermission)
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
                    child: TextField(
                      controller: controller,
                      decoration: InputDecoration(
                          border: const OutlineInputBorder(),
                          labelText: "路径".tl,
                          hintText: "为空表示使用App数据目录".tl),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
                    child: CheckboxListTile(
                      value: transform,
                      onChanged: (b) => setState(() {
                        transform = b!;
                      }),
                      title: Text("转移数据".tl),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.info_outline,
                          size: 18,
                        ),
                        const SizedBox(
                          width: 4,
                        ),
                        Expanded(
                          child: SizedBox(
                            child: Text("如需还原之前的下载, 将路径填写为下载数据的位置, 并取消勾选转移数据".tl),
                          ),
                        )
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                    child: Text("${"现在的路径为".tl}: ${DownloadManager().path}"),
                  )
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RadioListTile<String>(
                      title: Text("App数据目录".tl),
                      value: "",
                      groupValue: current,
                      onChanged: (value) => setState(() {
                            current = value!;
                          })),
                  for (int i = 0; i < widget.paths!.length; i++)
                    RadioListTile<String>(
                        title: Text(widget.paths![i]),
                        value: widget.paths![i],
                        groupValue: current,
                        onChanged: (value) => setState(() {
                              current = value!;
                            })),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: ListTile(
                      title: Text("允许储存权限".tl),
                      subtitle: Text("需要储存权限以选取任意目录".tl),
                      onTap: () {
                        const MethodChannel("pica_comic/settings")
                            .invokeMethod("files");
                        App.globalBack();
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: CheckboxListTile(
                      value: transform,
                      onChanged: (b) => setState(() {
                        transform = b!;
                      }),
                      title: Text("转移数据".tl),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.info_outline,
                          size: 18,
                        ),
                        const SizedBox(
                          width: 2,
                        ),
                        Expanded(
                          child: SizedBox(
                            child: Text("如需还原之前的下载, 将路径填写为下载数据的位置, 并取消勾选转移数据".tl),
                          ),
                        )
                      ],
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        FilledButton(
          onPressed: () async {
            if (App.isDesktop || widget.haveManageFilesPermission) {
              if (controller.text == appdata.settings[22]) return;
              var directory = Directory(controller.text);
              if (directory.existsSync() || controller.text == "") {
                var oldPath = appdata.settings[22];
                appdata.settings[22] = controller.text;
                if (transform) {
                  showToast(message: "正在复制文件".tl);
                  await Future.delayed(const Duration(milliseconds: 200));
                }
                var res = await downloadManager.updatePath(controller.text,
                    transform: transform);
                if (res == "ok") {
                  hideAllMessages();
                  if (context.mounted) {
                    context.pop();
                  }
                  showToast(message: "更新成功".tl);
                  appdata.updateSettings();
                } else {
                  appdata.settings[22] = oldPath;
                  showToast(message: res);
                }
              } else {
                showToast(message: "目录不存在".tl);
              }
            } else {
              if (appdata.settings[22] != current) {
                var oldPath = appdata.settings[22];
                appdata.settings[22] = current;
                if (transform) {
                  showToast(message: "正在复制文件".tl);
                  await Future.delayed(const Duration(milliseconds: 200));
                }
                var res = await downloadManager.updatePath(current,
                    transform: transform);
                if (res == "ok") {
                  App.globalBack();
                  showToast(message: "更新成功".tl);
                  appdata.updateSettings();
                } else {
                  appdata.settings[22] = oldPath;
                  showToast(message: res);
                }
              } else {
                App.globalBack();
              }
            }
          },
          child: Text("确认".tl),
        ),
      ],
    );
  }
}

void setExplorePages(BuildContext context) {
  showPopUpWidget(App.globalContext!, const SetExplorePages());
}

class SetExplorePages extends StatefulWidget {
  const SetExplorePages({Key? key}) : super(key: key);

  @override
  State<SetExplorePages> createState() => _SetExplorePagesState();
}

class _SetExplorePagesState extends State<SetExplorePages> {
  late List<String> _pages;
  var scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _pages = appdata.appSettings.explorePages
        .where((e) => e.trim().isNotEmpty)
        .toSet()
        .toList();
  }

  bool _changed = false;

  void _savePages() {
    _changed = true;
    appdata.appSettings.explorePages = List<String>.from(_pages);
    appdata.updateSettings();
  }

  @override
  void dispose() {
    scrollController.dispose();
    if (_changed) {
      Future.microtask(() {
        MyApp.updater?.call();
      });
    }
    super.dispose();
  }

  Widget buildItem(String i, int index, Set<String> allSet) {
    final displayTitle = allSet.contains(i) ? i.tl : "(无效) ${i.tl}";
    final dragHandle = ReorderableDragStartListener(
      index: index,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(
          App.isFluent ? fluent.FluentIcons.drag_object : Icons.drag_handle,
        ),
      ),
    );
    if (App.isFluent) {
      Widget removeButton = Padding(
        padding: const EdgeInsets.only(right: 4),
        child: fluent.IconButton(
          onPressed: () {
            setState(() {
              _pages.removeAt(index);
            });
            _savePages();
          },
          icon: const Icon(fluent.FluentIcons.delete),
        ),
      );

      return fluent.ListTile(
        title: Text(displayTitle),
        key: ValueKey('sep_$i'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            removeButton,
            dragHandle,
          ],
        ),
      );
    }
    Widget removeButton = Padding(
      padding: const EdgeInsets.only(right: 4),
      child: IconButton(
        tooltip: "移除".tl,
        onPressed: () {
          setState(() {
            _pages.removeAt(index);
          });
          _savePages();
        },
        icon: const Icon(Icons.delete_outline),
      ),
    );

    return ListTile(
      title: Text(displayTitle),
      key: ValueKey('sep_$i'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          removeButton,
          dragHandle,
        ],
      ),
    );
  }

  Widget buildNotShowPageSelector(String i, BuildContext context) {
    if (App.isFluent) {
      var widget = fluent.ListTile(title: Text(i.tl), key: Key(i));
      return InkWell(
        child: widget,
        onTap: () {
          App.back(context);
          setState(() {
            _pages.add(i);
          });
          _savePages();
        },
      );
    }
    var widget = ListTile(title: Text(i.tl), key: Key(i));
    return InkWell(
      child: widget,
      onTap: () {
        App.back(context);
        setState(() {
          _pages.add(i);
        });
        _savePages();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    var notShowPages = <String>[];
    var allPages = <String>[];
    for (var source in ComicSource.sources) {
      for (var page in source.explorePages) {
        allPages.add(page.title);
      }
    }
    final allSet = allPages.toSet();
    for (var i in allPages) {
      if (!_pages.contains(i)) {
        notShowPages.add(i);
      }
    }
    final hasInvalid = _pages.any((e) => !allSet.contains(e));

    var view = ReorderableListView.builder(
      scrollController: scrollController,
      buildDefaultDragHandles: false,
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).padding.bottom + 24,
      ),
      itemCount: _pages.length,
      onReorder: (oldIndex, newIndex) {
        setState(() {
          if (newIndex > oldIndex) {
            newIndex -= 1;
          }
          final item = _pages.removeAt(oldIndex);
          _pages.insert(newIndex, item);
        });
        _savePages();
      },
      itemBuilder: (context, index) => buildItem(_pages[index], index, allSet),
    );
    return PopUpWidgetScaffold(
      title: "探索页面".tl,
      tailing: [
        if (hasInvalid)
          Tooltip(
            message: "清理失效项".tl,
            child: IconButton(
              icon: const Icon(Icons.cleaning_services_outlined),
              onPressed: () {
                setState(() {
                  _pages.removeWhere((e) => !allSet.contains(e));
                });
                _savePages();
              },
            ),
          ),
        if (notShowPages.isNotEmpty)
          IconButton(
            onPressed: () {
              if (App.isFluent) {
                fluent.showDialog(
                  context: context,
                  builder: (context) {
                    return fluent.ContentDialog(
                      title: const Text("Add"),
                      content: SizedBox(
                        height: 300,
                        child: ListView(
                          children: notShowPages
                              .map((e) => buildNotShowPageSelector(e, context))
                              .toList(),
                        ),
                      ),
                      actions: [
                        fluent.Button(
                          onPressed: () => App.back(context),
                          child: Text("取消".tl),
                        )
                      ],
                    );
                  },
                );
                return;
              }
              showDialog(
                context: context,
                builder: (context) {
                  return SimpleDialog(
                    title: const Text("Add"),
                    children: notShowPages
                        .map((e) => buildNotShowPageSelector(e, context))
                        .toList(),
                  );
                },
              );
            },
            icon: const Icon(Icons.add),
          )
      ],
      body: view,
    );
  }
}

void clearUserData(BuildContext context) {
  if (App.isFluent) {
    fluent.showDialog(
      context: context,
      builder: (context) => fluent.ContentDialog(
        title: Text("警告".tl),
        content: Text("此操作无法撤销, 是否继续?".tl),
        actions: [
          fluent.Button(
              onPressed: () => App.globalBack(), child: Text("取消".tl)),
          fluent.FilledButton(
              onPressed: () async {
                await clearAppdata();
                App.offAll(() => const WelcomePage());
                MyApp.updater?.call();
              },
              child: Text("继续".tl)),
        ],
      ),
    );
    return;
  }
  showDialog(
      context: context,
      builder: (context) => ContentDialog(
            title: "警告".tl,
            content: Text("此操作无法撤销, 是否继续?".tl).paddingHorizontal(16).paddingVertical(8),
            actions: [
              Button.filled(
                  onPressed: () async {
                    await clearAppdata();
                    App.offAll(() => const WelcomePage());
                    MyApp.updater?.call();
                  },
                  child: Text("继续".tl)),
            ],
          ));
}

void exportDataSetting(BuildContext context) {
  final outerContext = context;
  void export(bool includeDownloads) async {
    final hostContext = outerContext.mounted ? outerContext : App.globalContext;
    if (hostContext == null) return;
    var dialog = showLoadingDialog(hostContext, allowCancel: false);
    bool res = false;
    try {
      res = await runExportData(includeDownloads);
    } catch (e) {
      showToast(message: e.toString());
    } finally {
      dialog.close();
    }
    showToast(message: res ? "成功导出".tl : "导出失败".tl);
  }

  if (App.isFluent) {
    fluent.showDialog(
        context: context,
        builder: (dialogContext) => fluent.ContentDialog(
              title: Text("导出用户数据".tl),
              content: Text("将导出设置, 账号, 历史记录, 下载内容, 本地收藏, 本地漫画文件夹, 漫画评论, 章节评论等数据".tl),
              actions: [
                fluent.Button(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: Text("取消".tl)),
                fluent.Button(
                    onPressed: () {
                      Navigator.of(dialogContext).pop();
                      export(false);
                    },
                    child: Text("导出不含下载的数据".tl)),
                fluent.FilledButton(
                    onPressed: () {
                      Navigator.of(dialogContext).pop();
                      export(true);
                    },
                    child: Text("导出所有数据".tl))
              ],
            ));
    return;
  }

  showDialog(
      context: context,
      builder: (dialogContext) => ContentDialog(
            title: "导出用户数据".tl,
            content: Text("将导出设置, 账号, 历史记录, 下载内容, 本地收藏, 本地漫画文件夹, 漫画评论, 章节评论等数据".tl).paddingHorizontal(16).paddingVertical(8),
            actions: [
              Button.text(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    export(false);
                  },
                  child: Text("导出不含下载的数据".tl)),
              Button.filled(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    export(true);
                  },
                  child: Text("导出所有数据".tl))
            ],
          ));
}

void importDataSetting(BuildContext context) {
  final outerContext = context;
  showDialog(
      context: context,
      builder: (dialogContext) => ContentDialog(
            title: "导入用户数据".tl,
            content: Text("${"将导入设置, 账号, 历史记录, 下载内容, 本地收藏, 本地漫画文件夹, 漫画评论, 章节评论等数据, 现在的所有数据将会被覆盖".tl}"
                "\n${"如果导入的数据中包含下载数据, 则当前的下载数据也将被覆盖".tl}").paddingHorizontal(16).paddingVertical(8),
            actions: [
              Button.filled(
                  onPressed: () async {
                    Navigator.of(dialogContext).pop();
                    final hostContext =
                        outerContext.mounted ? outerContext : App.globalContext;
                    if (hostContext == null) return;
                    var dialog = showLoadingDialog(hostContext, allowCancel: false);
                    bool v = false;
                    try {
                      v = await importData();
                    } catch (e) {
                      showToast(message: e.toString());
                    } finally {
                      dialog.close();
                    }
                    showToast(message: v ? "成功导入".tl : "导入失败".tl);
                  },
                  child: Text("继续".tl))
            ],
          ));
}

void syncDataSettings(BuildContext context) {
  var configs = ["", "", "", ""];
  if (appdata.settings[45] != "") {
    final parts = appdata.settings[45].split(';');
    for (int i = 0; i < 4 && i < parts.length; i++) {
      configs[i] = parts[i];
    }
  }
  String url = configs[0];
  String username = configs[1];
  String pwd = configs[2];
  String path = configs[3];
  String disableSync = appdata.settings[100];
  bool autoSync = appdata.implicitData[15] == '1';
  bool upload = true;
  bool isTesting = false;

  void saveConfig() {
    appdata.settings[45] = "$url;$username;$pwd;$path";
    appdata.settings[100] = disableSync;
    appdata.updateSettings();
  }

  if (App.isFluent) {
    fluent.showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => fluent.ContentDialog(
          title: const Text("Webdav"),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                fluent.TextBox(
                    onChanged: (s) { url = s; saveConfig(); },
                    controller: TextEditingController(text: url),
                    placeholder: "A valid WebDav directory URL",
                    prefix: const Padding(
                      padding: EdgeInsets.only(left: 8.0),
                      child: Text("URL"),
                    )),
                const SizedBox(height: 8),
                fluent.TextBox(
                    onChanged: (s) { username = s; saveConfig(); },
                    controller: TextEditingController(text: username),
                    prefix: Padding(
                      padding: const EdgeInsets.only(left: 8.0),
                      child: Text("用户名".tl),
                    )),
                const SizedBox(height: 8),
                fluent.TextBox(
                    onChanged: (s) { pwd = s; saveConfig(); },
                    controller: TextEditingController(text: pwd),
                    obscureText: true,
                    prefix: Padding(
                      padding: const EdgeInsets.only(left: 8.0),
                      child: Text("密码".tl),
                    )),
                const SizedBox(height: 8),
                fluent.TextBox(
                    onChanged: (s) { path = s; saveConfig(); },
                    controller: TextEditingController(text: path),
                    prefix: Padding(
                      padding: const EdgeInsets.only(left: 8.0),
                      child: Text("储存路径".tl),
                    ),
                    placeholder: "请确保路径存在".tl),
                const SizedBox(height: 8),
                fluent.TextBox(
                    onChanged: (s) { disableSync = s; saveConfig(); },
                    controller: TextEditingController(text: disableSync),
                    prefix: Padding(
                      padding: const EdgeInsets.only(left: 8.0),
                      child: Text("跳过同步字段(可选)".tl),
                    ),
                    placeholder: "field0, field1, field2, ...",
                    suffix: IconButton(
                      icon: const Icon(Icons.help_outline, size: 16),
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (_) => AlertDialog(
                            title: Text("跳过同步字段".tl),
                            content: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text("同步数据时跳过某些设置字段，这意味着这些字段不会被上传/覆盖。".tl),
                              ],
                            ),
                          ),
                        );
                      },
                    )),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.sync, size: 20),
                    const SizedBox(width: 8),
                    Text("自动同步数据".tl),
                    const Spacer(),
                    fluent.ToggleSwitch(
                      checked: autoSync,
                      onChanged: (v) {
                        setState(() {
                          autoSync = v;
                        });
                        appdata.implicitData[15] = v ? '1' : '0';
                        appdata.writeImplicitData();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text("操作:".tl),
                    const SizedBox(width: 8),
                    fluent.RadioButton(
                        checked: upload,
                        content: Text("上传数据".tl),
                        onChanged: (i) => setState(() => upload = true)),
                    const SizedBox(width: 16),
                    fluent.RadioButton(
                        checked: !upload,
                        content: Text("下载数据".tl),
                        onChanged: (i) => setState(() => upload = false)),
                  ],
                ),
                const SizedBox(height: 8),
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  child: autoSync
                      ? Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: fluent.FluentTheme.of(context)
                                .accentColor
                                .lightest,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.info_outline, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text("操作成功后，应用将自动与服务器同步数据。".tl),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 4, 0, 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.info_outline, size: 20),
                      const SizedBox(width: 4),
                      if (configs.length == 4)
                        Text("将URL留空以禁用同步".tl)
                      else
                        Text("已禁用".tl)
                    ],
                  ),
                )
              ],
            ),
          ),
          actions: [
            fluent.FilledButton(
              child: isTesting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ))
                  : Text("继续".tl),
              onPressed: isTesting
                  ? null
                  : () async {
                      if (url.trim().isEmpty &&
                          username.trim().isEmpty &&
                          pwd.trim().isEmpty) {
                        appdata.settings[45] = ";;;";
                        appdata.implicitData[15] = '0';
                        appdata.writeImplicitData();
                        appdata.updateSettings();
                        App.globalBack();
                        return;
                      }

                      saveConfig();
                      appdata.implicitData[15] = autoSync ? '1' : '0';
                      appdata.writeImplicitData();

                      // NOTE: manual upload/download is intentionally performed
                      // even when auto-sync is off. Previously the button did
                      // nothing at all in that case, which looked like a hang.

                      setState(() {
                        isTesting = true;
                      });
                      var configStr = "$url;$username;$pwd;$path";
                      // 配置不完整（比如只填了地址、没填用户名/密码）时
                      // _parseConfig 会返回 null，同步层直接当成「未配置」
                      // 返回 true —— 用户会看到「上传成功」，其实一个字节都
                      // 没传。这里先挡一道，给出明确提示。
                      if (!Webdav.isConfigured(configStr)) {
                        setState(() {
                          isTesting = false;
                        });
                        showToast(
                            message: "服务器地址不能为空，请检查 WebDAV 配置".tl);
                        return;
                      }
                      var res = upload
                          ? await Webdav.uploadData(configStr)
                          : await Webdav.downloadData(configStr);
                      if (!res) {
                        setState(() {
                          isTesting = false;
                        });
                        showToast(
                            message: (Webdav.lastError ??
                                    (upload ? "上传失败" : "下载失败"))
                                .tl);
                      } else {
                        App.globalBack();
                        showToast(
                            message: (upload ? "上传成功" : "下载成功").tl);
                      }
                    },
            ),
            fluent.Button(
              onPressed: () => App.globalBack(),
              child: Text("取消".tl),
            )
          ],
        ).paddingHorizontal(12),
      ),
    );
    return;
  }

  showDialog(
    context: context,
    useSafeArea: false,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => ContentDialog(
        title: "Webdav",
        content: SingleChildScrollView(
          child: Column(
            children: [
              TextField(
                  onChanged: (s) { url = s; saveConfig(); },
                  controller: TextEditingController(text: url),
                  decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      label: Text("URL"),
                      hintText: "A valid WebDav directory URL".tl)),
              const SizedBox(height: 8),
              TextField(
                  onChanged: (s) { username = s; saveConfig(); },
                  controller: TextEditingController(text: username),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    label: Text("用户名".tl),
                  )),
              const SizedBox(height: 8),
              TextField(
                  onChanged: (s) { pwd = s; saveConfig(); },
                  controller: TextEditingController(text: pwd),
                  obscureText: true,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    label: Text("密码".tl),
                  )),
              const SizedBox(height: 8),
              TextField(
                  onChanged: (s) { path = s; saveConfig(); },
                  controller: TextEditingController(text: path),
                  decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      label: Text("储存路径".tl),
                      hintText: "请确保路径存在".tl)),
              const SizedBox(height: 8),
              TextField(
                  onChanged: (s) { disableSync = s; saveConfig(); },
                  controller: TextEditingController(text: disableSync),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    label: Text("跳过同步字段(可选)".tl),
                    hintText: "field0, field1, field2, ...",
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.help_outline),
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (_) => AlertDialog(
                            title: Text("跳过同步字段".tl),
                            content: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text("同步数据时跳过某些设置字段，这意味着这些字段不会被上传/覆盖。".tl),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  )),
              const SizedBox(height: 8),
              ListTile(
                leading: Icon(Icons.sync),
                title: Text("自动同步数据".tl),
                contentPadding: EdgeInsets.zero,
                trailing: AdaptiveSwitch(
                  value: autoSync,
                  onChanged: (v) {
                    setState(() {
                      autoSync = v;
                    });
                    appdata.implicitData[15] = v ? '1' : '0';
                    appdata.writeImplicitData();
                  },
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text("操作:".tl),
                  Radio<bool>(
                      value: true,
                      groupValue: upload,
                      onChanged: (v) => setState(() => upload = true)),
                  Text("上传数据".tl),
                  Radio<bool>(
                      value: false,
                      groupValue: upload,
                      onChanged: (v) => setState(() => upload = false)),
                  Text("下载数据".tl),
                ],
              ),
              const SizedBox(height: 8),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                child: autoSync
                    ? Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .primaryContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text("操作成功后，应用将自动与服务器同步数据。".tl),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              const SizedBox(height: 8),
              Center(
                child: FilledButton(
                  child: isTesting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ))
                      : Text("继续".tl),
                  onPressed: isTesting
                      ? null
                      : () async {
                          if (url.trim().isEmpty &&
                              username.trim().isEmpty &&
                              pwd.trim().isEmpty) {
                            appdata.settings[45] = ";;;";
                            appdata.implicitData[15] = '0';
                            appdata.writeImplicitData();
                            appdata.updateSettings();
                            App.globalBack();
                            return;
                          }

                          saveConfig();
                          appdata.implicitData[15] = autoSync ? '1' : '0';
                          appdata.writeImplicitData();

                          // Manual upload/download runs regardless of the
                          // auto-sync switch.

                          setState(() {
                            isTesting = true;
                          });
                          var configStr = "$url;$username;$pwd;$path";
                          // 同上面的按钮：配置不完整时同步层会当成「未配置」
                          // 返回 true，导致误报「上传成功」。
                          if (!Webdav.isConfigured(configStr)) {
                            setState(() {
                              isTesting = false;
                            });
                            showToast(
                                message: "服务器地址不能为空，请检查 WebDAV 配置".tl);
                            return;
                          }
                          var res = upload
                              ? await Webdav.uploadData(configStr)
                              : await Webdav.downloadData(configStr);
                          if (!res) {
                            setState(() {
                              isTesting = false;
                            });
                            showToast(
                                message: (Webdav.lastError ??
                                        (upload ? "上传失败" : "下载失败"))
                                    .tl);
                          } else {
                            App.globalBack();
                            showToast(
                                message: (upload ? "上传成功" : "下载成功").tl);
                          }
                        },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 10, 0, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.info_outline, size: 20),
                    const SizedBox(width: 4),
                    if (configs.length == 4)
                      Text("将URL留空以禁用同步".tl)
                    else
                      Text("已禁用".tl)
                  ],
                ),
              )
            ],
          ).paddingHorizontal(12),
        ),
      ),
    ),
  );
}

void setCacheLimit() {
  int size = appdata.appSettings.cacheLimit;
  const minSize = 16;
  bool isValid = true;
  final FocusNode focusNode = FocusNode();
  final TextEditingController controller =
      TextEditingController(text: size.toString());
  if (App.isFluent) {
    fluent.showDialog(
      context: App.globalContext!,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          focusNode.requestFocus();
          return fluent.ContentDialog(
            title: Text("设置缓存限制".tl),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                fluent.InfoLabel(
                  label: "缓存大小".tl,
                  child: fluent.TextBox(
                    focusNode: focusNode,
                    controller: controller,
                    keyboardType: TextInputType.number,
                    onChanged: (s) {
                      size = int.tryParse(s) ?? 500;
                      setState(() {
                        isValid = size < minSize ? false : true;
                      });
                    },
                    suffix: const Text("MB"),
                    placeholder: isValid ? null : "${"不能小于".tl} $minSize MB",
                    foregroundDecoration: isValid
                        ? null
                        : fluent.ButtonState.all(BoxDecoration(
                            border: Border.all(color: Colors.red),
                          )),
                  ),
                ).paddingHorizontal(16),
              ],
            ),
            actions: [
              fluent.Button(
                onPressed: () => App.globalBack(),
                child: Text("取消".tl),
              ),
              fluent.FilledButton(
                child: Text("确认".tl),
                onPressed: () {
                  if (size < minSize) {
                    setState(() {
                      isValid = false;
                    });
                    return;
                  } else {
                    appdata.appSettings.cacheLimit = size;
                    appdata.writeData();
                    CacheManager().setLimitSize(size);
                    App.globalBack();
                  }
                },
              ),
            ],
          );
        },
      ),
    );
    return;
  }
  showDialog(
    context: App.globalContext!,
    useSafeArea: false,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        focusNode.requestFocus();
        return ContentDialog(
          title: "设置缓存限制".tl,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                focusNode: focusNode,
                controller: controller,
                keyboardType: TextInputType.number,
                onChanged: (s) {
                  size = int.tryParse(s) ?? 500;
                  setState(() {
                    isValid = size < minSize ? false : true;
                  });
                },
                decoration: InputDecoration(
                  border: OutlineInputBorder(
                    borderSide:
                        BorderSide(color: isValid ? Colors.grey : Colors.red),
                  ),
                  suffix: const Text("MB"),
                  errorText: isValid ? null : "${"不能小于".tl} $minSize MB",
                ),
              ).paddingHorizontal(16),
            ],
          ),
          actions: [
            Button.filled(
              child: Text("确认".tl),
              onPressed: () {
                if (size < minSize) {
                  setState(() {
                    isValid = false;
                  });
                  return;
                } else {
                  appdata.appSettings.cacheLimit = size;
                  appdata.writeData();
                  CacheManager().setLimitSize(size);
                  App.globalBack();
                }
              },
            ),
          ],
        );
      },
    ),
  );
}
