import 'package:flutter_test/flutter_test.dart';
import 'package:needtodo/model.dart';
import 'package:needtodo/store.dart';

import 'memory_storage.dart';

const _blue = 0xff204982;
const _green = 0xff217353;
final _day = DateTime(2026, 12, 18);

Todo _record(String id, int start, {double? size, int? color}) => Todo(
  id: id,
  date: dayKey(_day),
  title: id,
  startMinute: start,
  endMinute: start + 30,
  captionSize: size,
  captionColor: color,
);

void _expectFont(Todo record, double? size, int? color) {
  expect(record.captionSize, size, reason: record.id);
  expect(record.captionColor, color, reason: record.id);
}

void main() {
  late MemoryStorage storage;
  late AppStore store;

  setUp(() async {
    storage = MemoryStorage();
    store = AppStore(storage)
      ..local = true
      ..ready = true;
    await store.enterLocal();
  });

  tearDown(() => store.shutdown());

  Future<void> restart() async {
    await store.shutdown();
    store = AppStore(storage);
    await store.load();
    expect(store.local, isTrue);
  }

  Todo record(String id) =>
      store.recordsFor(_day).singleWhere((item) => item.id == id);

  test(
    'each activity keeps its own size and color through edits and restart',
    () async {
      await store.saveRecord(_record('读书', 480, size: 16, color: _blue));
      await store.saveRecord(_record('散步', 540, size: 14, color: _green));
      await store.saveRecord(_record('午餐', 720));
      await store.saveRecord(record('读书').copy(captionSize: 18));
      await store.saveRecord(record('散步').copy(captionColor: _blue));
      await store.saveRecord(record('读书').copy(title: '读完第三章'));
      await restart();

      expect(record('读书').title, '读完第三章');
      _expectFont(record('读书'), 18, _blue);
      _expectFont(record('散步'), 14, _blue);
      _expectFont(record('午餐'), null, null);
      expect(store.document.tasks, isEmpty);

      await store.saveRecord(record('读书').copy(resetCaption: true));
      await restart();
      _expectFont(record('读书'), null, null);
      expect(record('读书').title, '读完第三章');
      _expectFont(record('散步'), 14, _blue);
    },
  );

  test(
    'a merged caption can change without overwriting either original',
    () async {
      await store.saveRecord(_record('早餐', 450, size: 16, color: _blue));
      await store.saveRecord(_record('晨会', 540, size: 14, color: _green));
      await store.mergeRecords(store.recordsFor(_day));
      final merged = store.recordsFor(_day).single;
      _expectFont(merged, 16, _blue);
      await store.saveRecord(
        merged.copy(captionSize: 18, captionColor: 0xff953748),
      );
      await restart();

      final saved = store.recordsFor(_day).single;
      _expectFont(saved, 18, 0xff953748);
      expect(saved.parts.map((original) => original.id), ['早餐', '晨会']);
      _expectFont(saved.parts.first, 16, _blue);
      _expectFont(saved.parts.last, 14, _green);
      await store.splitRecord(saved);
      await restart();

      expect(store.recordsFor(_day), hasLength(2));
      _expectFont(record('早餐'), 16, _blue);
      _expectFont(record('晨会'), 14, _green);
    },
  );

  test(
    'legacy activity JSON has no font override until explicitly styled',
    () async {
      await storage.write('local', {
        'revision': 0,
        'document': Document().toJson(),
        'activityRecords': [
          {
            'id': 'legacy',
            'date': dayKey(_day),
            'scope': 'day',
            'title': '旧记录',
            'startMinute': 600,
            'endMinute': 640,
            'created': '2026-12-18T02:00:00Z',
            'updated': '2026-12-18T02:00:00Z',
          },
        ],
      });
      await restart();
      _expectFont(record('legacy'), null, null);
      await store.saveRecord(record('legacy').copy(title: '旧记录已编辑'));
      await store.saveRecord(_record('仅字号', 680, size: 16));
      await store.saveRecord(_record('仅颜色', 750, color: _green));
      await restart();

      _expectFont(record('legacy'), null, null);
      _expectFont(record('仅字号'), 16, null);
      _expectFont(record('仅颜色'), null, _green);
      await store.saveRecord(
        record('legacy').copy(captionSize: 14, captionColor: _blue),
      );
      await restart();
      final upgraded = record('legacy');
      _expectFont(upgraded, 14, _blue);
      expect(upgraded.title, '旧记录已编辑');
      expect((upgraded.startMinute, upgraded.endMinute), (600, 640));
    },
  );
}
