part of pica_settings;

class MultiPagesFilter extends StatefulWidget {
  const MultiPagesFilter(this.title, this.settingsIndex, this.pages,
      {super.key, this.onChange, this.helpContent});

  final String title;

  final int settingsIndex;

  // key - showName
  final Map<String, String> pages;

  final VoidCallback? onChange;

  final String? helpContent;

  @override
  State<MultiPagesFilter> createState() => _MultiPagesFilterState();
}

class _MultiPagesFilterState extends State<MultiPagesFilter> {
  late List<String> keys;

  @override
  void initState() {
    keys = appdata.settings[widget.settingsIndex]
        .split(",")
        .where((e) => e.trim().isNotEmpty)
        .toSet()
        .toList();
    super.initState();
  }

  var scrollController = ScrollController();

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasInvalid = keys.any((k) => !widget.pages.containsKey(k));
    var view = ReorderableListView.builder(
      scrollController: scrollController,
      buildDefaultDragHandles: false,
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).padding.bottom + 24,
      ),
      itemCount: keys.length,
      onReorder: (oldIndex, newIndex) {
        setState(() {
          if (newIndex > oldIndex) {
            newIndex -= 1;
          }
          final item = keys.removeAt(oldIndex);
          keys.insert(newIndex, item);
        });
        updateSetting();
      },
      itemBuilder: (context, index) => buildItem(keys[index], index),
    );

    return PopUpWidgetScaffold(
      title: widget.title,
      tailing: [
        if (hasInvalid)
          Tooltip(
            message: "清理失效项".tl,
            child: IconButton(
              icon: const Icon(Icons.cleaning_services_outlined),
              onPressed: () {
                setState(() {
                  keys.removeWhere((k) => !widget.pages.containsKey(k));
                });
                updateSetting();
              },
            ),
          ),
        if (widget.helpContent != null)
          Tooltip(
            message: "帮助".tl,
            child: IconButton(
              icon: const Icon(Icons.help_outline),
              onPressed: () {
                final helpParts = widget.helpContent!.split('\n');
                final helpTitle = helpParts[0];
                final helpBody =
                    helpParts.length > 1 ? helpParts.skip(1).join('\n') : '';
                showDialog(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(helpTitle),
                    content: Text(helpBody),
                    actions: [
                      FilledButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text("确定".tl),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        if (widget.pages.keys.any((k) => !keys.contains(k)))
          IconButton(onPressed: showAddDialog, icon: const Icon(Icons.add))
      ],
      body: view,
    );
  }

  Widget buildItem(String key, int index) {
    Widget removeButton = Padding(
      padding: const EdgeInsets.only(right: 4),
      child: IconButton(
        tooltip: "移除".tl,
        onPressed: () {
          setState(() {
            keys.removeAt(index);
          });
          updateSetting();
        },
        icon: const Icon(Icons.delete_outline),
      ),
    );

    Widget dragHandle = ReorderableDragStartListener(
      index: index,
      child: const Padding(
        padding: EdgeInsets.all(8),
        child: Icon(Icons.drag_handle),
      ),
    );

    if (App.isFluent) {
      return fluent.ListTile(
        title: Text(widget.pages[key] ?? "(无效) $key"),
        key: ValueKey('mpf_$key'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            removeButton,
            dragHandle,
          ],
        ),
      );
    }

    return ListTile(
      title: Text(widget.pages[key] ?? "(无效) $key"),
      key: ValueKey('mpf_$key'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          removeButton,
          dragHandle,
        ],
      ),
    );
  }

  void showAddDialog() {
    var canAdd = <String, String>{};
    widget.pages.forEach((key, value) {
      if (!keys.contains(key)) {
        canAdd[key] = value;
      }
    });
    var selected = <String>[];
    if (App.isFluent) {
      fluent.showDialog(
        context: context,
        builder: (context) {
          return StatefulBuilder(
            builder: (context, setState) {
              return fluent.ContentDialog(
                title: Text("Add".tl),
                content: SizedBox(
                  height: 300,
                  child: ListView(
                    children: canAdd.entries
                        .map((e) => fluent.Checkbox(
                              checked: selected.contains(e.key),
                              content: Text(e.value),
                              onChanged: (value) {
                                setState(() {
                                  if (value!) {
                                    selected.add(e.key);
                                  } else {
                                    selected.remove(e.key);
                                  }
                                });
                              },
                            ))
                        .toList(),
                  ),
                ),
                actions: [
                  if (selected.length < canAdd.length)
                    fluent.Button(
                      child: Text("全选".tl),
                      onPressed: () {
                        setState(() {
                          selected = canAdd.keys.toList();
                        });
                      },
                    )
                  else
                    fluent.Button(
                      child: Text("取消全选".tl),
                      onPressed: () {
                        setState(() {
                          selected.clear();
                        });
                      },
                    ),
                  const SizedBox(width: 8),
                  fluent.FilledButton(
                    onPressed: selected.isNotEmpty
                        ? () {
                            this.setState(() {
                              keys.addAll(selected);
                            });
                            updateSetting();
                            App.back(context);
                          }
                        : null,
                    child: Text("Add".tl),
                  ),
                ],
              );
            },
          );
        },
      );
      return;
    }
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return ContentDialog(
              title: "添加".tl,
              content: SizedBox(
                width: 300,
                height: 400,
                child: ListView(
                  children: canAdd.entries
                      .map((e) => CheckboxListTile(
                            value: selected.contains(e.key),
                            title: Text(e.value),
                            key: Key(e.key),
                            onChanged: (value) {
                              setState(() {
                                if (value!) {
                                  selected.add(e.key);
                                } else {
                                  selected.remove(e.key);
                                }
                              });
                            },
                          ))
                      .toList(),
                ),
              ),
              actions: [
                if (selected.length < canAdd.length)
                  Button.text(
                    onPressed: () {
                      setState(() {
                        selected = canAdd.keys.toList();
                      });
                    },
                    child: Text("全选".tl),
                  )
                else
                  Button.text(
                    onPressed: () {
                      setState(() {
                        selected.clear();
                      });
                    },
                    child: Text("取消全选".tl),
                  ),
                Button.filled(
                  onPressed: () {
                    this.setState(() {
                      keys.addAll(selected);
                    });
                    updateSetting();
                    Navigator.pop(context);
                  },
                  disabled: selected.isEmpty,
                  child: Text("添加".tl),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void updateSetting() {
    appdata.settings[widget.settingsIndex] = keys.join(",");
    appdata.updateSettings();
    widget.onChange?.call();
  }
}
