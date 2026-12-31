import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/network/webdav.dart';

/// 构造备份文件名：`<unix秒>.picadata`，与上传时写入的名字格式一致。
///
/// 用本地时间构造再取毫秒时间戳，[backupsToDelete] 内部同样会 `toLocal()`
/// 还原成日期，两边走的是同一条路径，不受运行机器时区影响。
String _backup(DateTime local) =>
    '${local.millisecondsSinceEpoch ~/ 1000}.picadata';

String _version(DateTime local) =>
    '${local.millisecondsSinceEpoch ~/ 1000}';

void main() {
  group('backupsToDelete 保留策略', () {
    test('同一天的旧备份全部删除，只留本次新写入的那份', () {
      final newVersion = _version(DateTime(2026, 12, 6, 20));
      final paths = [
        _backup(DateTime(2026, 12, 6, 9)),
        _backup(DateTime(2026, 12, 6, 14)),
      ];
      expect(
        backupsToDelete(paths: paths, newVersion: newVersion),
        unorderedEquals(paths),
      );
    });

    test('今天 + 前两天，共三个日期，一份都不删', () {
      final newVersion = _version(DateTime(2026, 12, 6, 20));
      final paths = [
        _backup(DateTime(2026, 12, 4, 10)),
        _backup(DateTime(2026, 12, 5, 10)),
      ];
      expect(backupsToDelete(paths: paths, newVersion: newVersion), isEmpty);
    });

    test('出现第四个日期时，删掉最老的那一天', () {
      final newVersion = _version(DateTime(2026, 12, 6, 20));
      final oldest = _backup(DateTime(2026, 12, 2, 10));
      final paths = [
        oldest,
        _backup(DateTime(2026, 12, 4, 10)),
        _backup(DateTime(2026, 12, 5, 10)),
      ];
      expect(backupsToDelete(paths: paths, newVersion: newVersion), [oldest]);
    });

    test('隔很久才同步一次，仍然保留三个日期，不会被清空', () {
      // 这是这条策略的关键：数的是「有备份的日期」，不是日历天数。
      final newVersion = _version(DateTime(2026, 12, 20, 10));
      final paths = [
        _backup(DateTime(2026, 11, 1, 10)),
        _backup(DateTime(2026, 11, 20, 10)),
      ];
      expect(backupsToDelete(paths: paths, newVersion: newVersion), isEmpty);
    });

    test('同一天多份 + 更早日期混合时，只留每天的最后一版', () {
      final newVersion = _version(DateTime(2026, 12, 6, 20));
      final sameDayEarly = _backup(DateTime(2026, 12, 6, 8));
      final sameDayLater = _backup(DateTime(2026, 12, 6, 15));
      final yesterday = _backup(DateTime(2026, 12, 5, 22));
      final dayBefore = _backup(DateTime(2026, 12, 4, 7));
      final tooOld = _backup(DateTime(2026, 12, 3, 7));
      final paths = [
        sameDayEarly,
        sameDayLater,
        yesterday,
        dayBefore,
        tooOld,
      ];
      final deleted = backupsToDelete(paths: paths, newVersion: newVersion);
      expect(deleted, unorderedEquals([sameDayEarly, sameDayLater, tooOld]));
      expect(deleted, isNot(contains(yesterday)));
      expect(deleted, isNot(contains(dayBefore)));
    });

    test('认不出日期的文件不删', () {
      final newVersion = _version(DateTime(2026, 12, 6, 20));
      final paths = ['backup.picadata', 'abc.picadata', '0.picadata'];
      expect(backupsToDelete(paths: paths, newVersion: newVersion), isEmpty);
    });

    test('空列表不报错', () {
      expect(backupsToDelete(paths: [], newVersion: '1764000000'), isEmpty);
    });

    test('跨 UTC 日界不会被拆成两天', () {
      // 老代码用 `version ~/ 86400` 切 UTC 日，东八区 08:00 才跨天，
      // 于是同一天早上和下午会被当成两天。这里必须判为同一天。
      final morning = _backup(DateTime(2026, 12, 6, 7, 30));
      final evening = _backup(DateTime(2026, 12, 6, 22, 30));
      final newVersion = _version(DateTime(2026, 12, 6, 23, 50));
      expect(
        backupsToDelete(paths: [morning, evening], newVersion: newVersion),
        unorderedEquals([morning, evening]),
      );
    });
  });
}
