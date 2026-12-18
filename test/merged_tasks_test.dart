import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:needtodo/model.dart';
import 'package:needtodo/storage.dart';
import 'package:needtodo/store.dart';

import 'memory_storage.dart';

const _date = '2026-12-17';
const _png = 'data:image/png;base64,iVBORw0KGgo=';
const _jpeg = 'data:image/jpeg;base64,/9j/2Q==';
const _added = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUg==';

Todo _task(String id, int start, int? end, {List<String>? images}) => Todo(
  id: id,
  title: id,
  date: _date,
  startMinute: start,
  endMinute: end,
  images: images,
);

List<Todo> _live(AppStore store) =>
    store.document.tasks.where((t) => !t.deleted).toList();

class _TestStorage extends MemoryStorage {
  var writes = 0;
  bool fail = false;

  @override
  Future<void> write(String key, Map<String, dynamic> data) async {
    writes++;
    if (fail) throw const FileSystemException('disk full');
    await super.write(key, data);
  }
}

void main() {
  test('legacy documents stay compact and edits keep photo snapshots', () {
    final plain = _task('a', 0, 10);
    expect(plain.toJson(), isNot(contains('images')));
    expect(plain.toJson(), isNot(contains('parts')));
    final source = [_png];
    final task = plain.copy(images: source);
    source.clear();
    final restored = Todo.fromJson(task.copy(done: true).toJson());
    expect(restored.done, isTrue);
    expect(restored.images, [_png]);
    expect(() => restored.images.add(_jpeg), throwsUnsupportedError);
    final startOnly = restored.copy(clearEnd: true, parts: [plain]);
    expect(startOnly.startMinute, 0);
    expect(startOnly.endMinute, isNull);
    expect(startOnly.copy(title: '换标题').parts.single, plain);
    expect(startOnly.images, [_png]);
    expect(restored.copy(images: []).toJson()['images'], isEmpty);
    expect(restored.copy(deleted: true).toJson().keys.toSet(), {
      'id',
      'deleted',
      'updated',
    });
    final mixed = Todo.fromJson({
      ...plain.toJson(),
      'images': [
        null,
        0,
        'https://example.org',
        'data:image/png;base64,',
        _png,
      ],
    });
    expect(mixed.images, [_png]);
  });

  test(
    'repeated merge and restart restore originals and added photos',
    () async {
      final dir = await Directory.systemTemp.createTemp('calendar-art-merge-');
      addTearDown(() => dir.delete(recursive: true));
      final reminder = DateTime.utc(2030, 1, 1);
      final a = _task('甲', 0, 300, images: [_png]).copy(done: true);
      final b = _task(
        '乙',
        60,
        90,
        images: [_jpeg, _png],
      ).copy(category: '学习', level: 'urgent', reminder: reminder);
      final c = _task('丙', 1439, null);
      final first = AppStore(JsonStorage(dir));
      await first.enterLocal();
      for (final task in [a, b, c]) {
        await first.saveTask(task);
      }
      await first.mergeTasks([b, a]);
      final pair = _live(first).singleWhere((t) => t.parts.isNotEmpty);
      expect(pair.startMinute, 0);
      expect(pair.endMinute, 300);
      expect(pair.done, isFalse);
      expect(pair.reminder, reminder);
      expect(pair.images, [_png, _jpeg]);
      expect(pair.title.indexOf('甲'), lessThan(pair.title.indexOf('乙')));
      await first.mergeTasks([c, pair]);
      final group = _live(first).single;
      expect(group.endMinute, 1440);
      expect(group.parts.map((t) => t.id), ['甲', '乙', '丙']);
      expect(group.parts.every((t) => t.parts.isEmpty), isTrue);
      await first.saveTask(group.copy(images: [...group.images, _added]));
      await first.toggleTask(_live(first).single);
      await first.shutdown();

      final restarted = AppStore(JsonStorage(dir));
      await restarted.load();
      final saved = _live(restarted).single;
      expect(saved.done, isTrue);
      expect(saved.images, [_png, _jpeg, _added]);
      expect(saved.parts.map((t) => t.toJson()), [
        a.toJson(),
        b.toJson(),
        c.toJson(),
      ]);
      await restarted.splitTask(saved);
      await restarted.shutdown();

      final reopened = AppStore(JsonStorage(dir));
      await reopened.load();
      final restored = {for (final t in _live(reopened)) t.id: t};
      expect(restored.keys.toSet(), {'甲', '乙', '丙'});
      expect(restored['甲']!.images, [_png, _added]);
      expect(restored['甲']!.done, isTrue);
      expect(restored['乙']!.done, isFalse);
      expect(restored['乙']!.images, [_jpeg, _png]);
      expect(restored['乙']!.category, '学习');
      expect(restored['乙']!.level, 'urgent');
      expect(restored['乙']!.reminder, reminder);
      expect(restored['乙']!.created, b.created);
      expect(restored['丙']!.endMinute, isNull);
      final backup = await File('${dir.path}/local.json.bak').readAsString();
      final previous = Document.fromJson(
        object(jsonDecode(backup)['document']),
      );
      expect(previous.tasks.singleWhere((t) => !t.deleted).parts, hasLength(3));
      await reopened.shutdown();
    },
  );

  test('invalid selections cannot change local data', () async {
    final storage = _TestStorage();
    final store = AppStore(storage)..local = true;
    addTearDown(store.shutdown);
    final a = _task('a', 1, 20), b = _task('b', 30, 40);
    for (final invalid in [
      a,
      b.copy(scope: 'week'),
      b.copy(scope: 'month'),
      b.copy(date: '2026-12-18'),
      b.copy(deleted: true),
      b.copy(clearTime: true),
      b.copy(startMinute: -1),
      b.copy(endMinute: 30),
      b.copy(endMinute: 1441),
      _task('course:123', 30, 40),
      Todo(id: 'mark', title: '课', courseId: '1', date: _date, startMinute: 1),
    ]) {
      store.document.tasks = [a, invalid];
      await expectLater(store.mergeTasks([a, invalid]), throwsException);
    }
    store.document.tasks = [a];
    await expectLater(store.mergeTasks([a]), throwsException);
    await expectLater(store.mergeTasks([a, b]), throwsException);
    await expectLater(store.splitTask(a), throwsException);
    expect(storage.writes, 0);
    expect(store.generation, 0);
  });

  test(
    'one commit, no stale overwrite, disk failure remains retryable',
    () async {
      final storage = _TestStorage();
      final store = AppStore(storage)..local = true;
      addTearDown(store.shutdown);
      final a = _task('a', 5, 15), b = _task('b', 20, 25).copy(done: true);
      store.document.tasks = [a, b];
      final edit = store.toggleTask(a);
      final stale = store.mergeTasks([a, b]);
      await edit;
      await expectLater(stale, throwsException);
      expect(storage.writes, 1);
      final chosen = _live(store);
      storage.fail = true;
      await expectLater(
        store.mergeTasks(chosen),
        throwsA(isA<FileSystemException>()),
      );
      expect(_live(store), chosen);
      storage.fail = false;
      await store.mergeTasks(chosen);
      expect(storage.writes, 3);
      final group = _live(store).single;
      expect(group.done, isTrue);
      await expectLater(store.saveTask(a.copy(title: '改名')), throwsException);
      await store.toggleTask(group);
      await expectLater(store.splitTask(group), throwsException);
      final current = _live(store).single;
      storage.fail = true;
      await expectLater(
        store.splitTask(current),
        throwsA(isA<FileSystemException>()),
      );
      expect(_live(store).single, current);
      storage.fail = false;
      await store.splitTask(current);
      await expectLater(store.splitTask(current), throwsException);
      expect(_live(store).map((t) => t.id), ['a', 'b']);
      expect(storage.writes, 6);
    },
  );

  test('older clients cannot silently remove local photos or parts', () async {
    final store = AppStore(MemoryStorage())..local = true;
    addTearDown(store.shutdown);
    final a = _task('a', 10, 20, images: [_png]), b = _task('b', 30, 45);
    store.document.tasks = [a, b];
    await store.mergeTasks([a, b]);
    final group = _live(store).single;
    final stamp = group.updated.add(const Duration(days: 1));
    final oldClient = group.copy(done: true, updated: stamp).toJson()
      ..remove('images')
      ..remove('parts');
    final remote = Document(tasks: [Todo.fromJson(oldClient)]);
    final merged = mergeDocuments(store.document, remote).clone();
    final task = merged.tasks.singleWhere((t) => !t.deleted);
    expect(task.done, isTrue);
    expect(task.updated, stamp);
    expect(task.parts, hasLength(2));
    expect(task.images, [_png]);
    remote.tasks = [task.copy(images: [], updated: stamp)];
    final cleared = mergeDocuments(store.document, remote);
    expect(cleared.tasks.singleWhere((t) => !t.deleted).images, isEmpty);
    store.document.tasks.add(a);
    store.document.tasks.removeWhere((t) => t.id == a.id && t.deleted);
    await expectLater(store.splitTask(group), throwsException);
    expect(_live(store), hasLength(2));
  });
}
