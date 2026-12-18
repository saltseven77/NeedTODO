import 'user_message.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'model.dart';
import 'course.dart';
import 'storage.dart';
import 'platform_services.dart' show native;

import 'package:flutter/services.dart' show MissingPluginException;

Document mergeDocuments(Document local, Document remote) {
  final tasks = {for (final t in remote.tasks) t.id: t};
  for (final t in local.tasks) {
    final previous = tasks[t.id];
    if (previous == null || !t.updated.isBefore(previous.updated)) {
      tasks[t.id] = t;
    } else {
      tasks[t.id] = previous.retainingLocalDetails(t);
    }
  }
  final appearance = local.appearanceUpdated.isBefore(remote.appearanceUpdated)
      ? remote
      : local;
  final courses = {for (final c in remote.courses) c.id: c};
  for (final c in local.courses) {
    if (courses[c.id] == null || !c.updated.isBefore(courses[c.id]!.updated)) {
      courses[c.id] = c;
    }
  }
  return Document(
    courses: courses.values.toList(),
    journals: (() {
      final entries = {...remote.journals};
      for (final entry in local.journals.entries) {
        entries[entry.key] = entries[entry.key] == null
            ? entry.value.clone()
            : mergeJournalWeeks(entry.value, entries[entry.key]!);
      }
      return entries;
    })(),
    dateHeaders: (() {
      final entries = {...remote.dateHeaders};
      for (final entry in local.dateHeaders.entries) {
        if (entries[entry.key] == null ||
            !entry.value.updated.isBefore(entries[entry.key]!.updated)) {
          entries[entry.key] = entry.value;
        }
      }
      return entries;
    })(),
    tasks: tasks.values.toList(),
    list:
        (local.list.updated.isBefore(remote.list.updated)
                ? remote.list
                : local.list)
            .clone(),
    calendar:
        (local.calendar.updated.isBefore(remote.calendar.updated)
                ? remote.calendar
                : local.calendar)
            .clone(),
    reminders:
        (local.reminders.updated.isBefore(remote.reminders.updated)
                ? remote.reminders
                : local.reminders)
            .clone(),
    holidays: (() {
      final entries = {for (final h in remote.holidays) h.id: h};
      for (final h in local.holidays) {
        if (entries[h.id] == null ||
            !h.updated.isBefore(entries[h.id]!.updated)) {
          entries[h.id] = h;
        }
      }
      return entries.values.toList();
    })(),
    appearanceUpdated: appearance.appearanceUpdated,
  );
}

// Send references instead of duplicating photo data in calendar IPC requests.
// Recheck them inside the single-writer queue before changing the document.
String _taskVersion(Todo task) =>
    sha256.convert(utf8.encode(jsonEncode(task.toJson()))).toString();

Map<String, String> _taskRef(Todo task) => {
  'id': task.id,
  'version': _taskVersion(task),
};

Todo _checkedTask(Map<String, Todo> byId, dynamic ref) {
  final request = object(ref);
  final task = byId[request['id']];
  if (task == null ||
      task.deleted ||
      request['version'] != _taskVersion(task)) {
    throw Exception('日程已变更，请重新选择');
  }
  return task;
}

void _checkTimedTask(Todo task) {
  final start = task.startMinute, end = task.endMinute;
  final date = DateTime.tryParse(task.date);
  if (task.deleted ||
      task.id.isEmpty ||
      task.id.startsWith('course:') ||
      task.courseId != null ||
      task.scope != 'day' ||
      date == null ||
      dayKey(date) != task.date ||
      start == null ||
      start < 0 ||
      start >= 1440 ||
      (end != null && (end <= start || end > 1440))) {
    throw Exception('请选择有具体时间的日计划，课程不能合并');
  }
}

DateTime _afterTasks(Iterable<Todo> tasks) {
  var stamp = DateTime.now().toUtc();
  for (final task in tasks) {
    if (!stamp.isAfter(task.updated)) {
      stamp = task.updated.toUtc().add(const Duration(microseconds: 1));
    }
  }
  return stamp;
}

void _checkParts(List<Todo> parts, Map<String, Todo> byId) {
  if (parts.length < 2) throw Exception('没有可拆回的原始日程');
  final ids = <String>{};
  for (final part in parts) {
    _checkTimedTask(part);
    if (part.parts.isNotEmpty ||
        !ids.add(part.id) ||
        byId[part.id]?.deleted == false) {
      throw Exception('原始日程已变更，请重新选择');
    }
  }
}

Todo _tombstone(Todo task, DateTime stamp) =>
    Todo.fromJson(task.copy(deleted: true, updated: stamp).toJson());

String _combinedTitle(List<Todo> tasks) {
  final title = tasks.map((t) => t.title).join(' · ');
  if (title.length <= 160) return title;
  // Keep the service's UTF-16 title limit without splitting surrogate pairs.
  var end = 159;
  if ((title.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
  return '${title.substring(0, end)}…';
}

void _mergeTasks(Document next, List<dynamic> refs) {
  final byId = {for (final t in next.tasks) t.id: t};
  final selected = refs.map((ref) => _checkedTask(byId, ref)).toList()
    ..sort(compareTaskTime);
  final ids = selected.map((t) => t.id).toSet();
  if (selected.length < 2 || ids.length != selected.length) {
    throw Exception('请至少选择两项不同的日程');
  }
  final first = selected.first;
  final parts = <Todo>[];
  final photos = <String>{};
  DateTime? reminder;
  var end = 0;
  for (final task in selected) {
    _checkTimedTask(task);
    if (task.date != first.date) throw Exception('只能合并同一天的日程');
    if (task.parts.isNotEmpty) _checkParts(task.parts, byId);
    parts.addAll(task.parts.isEmpty ? [task] : task.parts);
    photos.addAll(task.images);
    end = max(end, task.endMinute ?? minuteAfterStart(task.startMinute!));
    final time = task.reminder;
    if (!task.done &&
        time != null &&
        (reminder == null || time.isBefore(reminder))) {
      reminder = time;
    }
  }
  if (parts.map((t) => t.id).toSet().length != parts.length) {
    throw Exception('原始日程重复，无法合并');
  }
  parts.sort(compareTaskTime);
  final stamp = _afterTasks(selected);
  for (final task in selected) {
    byId[task.id] = _tombstone(task, stamp);
  }
  next.tasks = byId.values.toList()
    ..add(
      Todo(
        title: _combinedTitle(selected),
        date: first.date,
        startMinute: first.startMinute,
        endMinute: end,
        level: first.level,
        category: first.category,
        sheetColor: first.sheetColor,
        captionSize: first.captionSize,
        captionColor: first.captionColor,
        coverX:
            selected.where((t) => t.images.isNotEmpty).firstOrNull?.coverX ?? 0,
        coverY:
            selected.where((t) => t.images.isNotEmpty).firstOrNull?.coverY ?? 0,
        done: selected.every((task) => task.done),
        reminder: reminder,
        updated: stamp,
        parts: parts,
        images: photos.isEmpty ? null : photos.toList(),
      ),
    );
}

void _splitTask(Document next, dynamic ref) {
  final byId = {for (final t in next.tasks) t.id: t};
  final group = _checkedTask(byId, ref);
  if (group.courseId != null || group.id.startsWith('course:')) {
    throw Exception('课程不能拆分');
  }
  final parts = group.parts;
  _checkParts(parts, byId);
  final stamp = _afterTasks([
    group,
    ...parts,
    for (final part in parts) ?byId[part.id],
  ]);
  final originals = parts.expand((t) => t.images).toSet();
  final added = group.images.where((image) => !originals.contains(image));
  byId[group.id] = _tombstone(group, stamp);
  for (final part in parts) {
    byId[part.id] = part.copy(
      updated: stamp,
      images: part == parts.first && added.isNotEmpty
          ? [...part.images, ...added]
          : null,
    );
  }
  next.tasks = byId.values.toList();
}

class AppStore extends ChangeNotifier {
  final JsonStorage storage;
  final FlutterSecureStorage vault;
  final Uri? peer;
  final String peerToken;
  final String api;
  final http.Client client;
  Document document = Document();
  Map<String, dynamic> _deviceSettings = {}, _sharedStyles = {};
  String get _settingsKey => '$_key-device-settings';
  List<Todo> scheduleBetween(DateTime from, DateTime until) => courseSchedule(
    document,
    from,
    until,
    grid: courseGrid,
    appearance: timetableAppearance,
    levelFor: courseLevel,
  );
  List<Todo> schedule(String scope, DateTime date) {
    final start = scope == 'month'
        ? DateTime(date.year, date.month)
        : scope == 'week'
        ? dayOnly(date).subtract(Duration(days: date.weekday - 1))
        : dayOnly(date);
    final end = scope == 'month'
        ? DateTime(date.year, date.month + 1)
        : DateTime(
            start.year,
            start.month,
            start.day + (scope == 'week' ? 7 : 1),
          );
    return tasksForPeriod(scheduleBetween(start, end), scope, date);
  }

  List<Todo> calendarSchedule(DateTime date) {
    final start = DateTime(date.year, date.month);
    final monday = start.subtract(Duration(days: start.weekday - 1));
    return scheduleBetween(monday, monday.add(const Duration(days: 42)));
  }

  Document serviceDocument() {
    final now = DateTime.now();
    return document.clone()
      ..tasks = scheduleBetween(
        DateTime(now.year, now.month - 1),
        DateTime(now.year, now.month + 2),
      );
  }

  CourseGrid get courseGrid =>
      CourseGrid.fromJson(object(_deviceSettings['courseGrid']));
  Map<String, dynamic> get _courseColorMap {
    final saved = object(_deviceSettings['courseColorMap']);
    if (saved.isNotEmpty) return saved;
    final result = <String, dynamic>{};
    for (final c in document.courses) {
      if (c.color != null) {
        final key = '${c.color}:${c.textColor ?? 0xff64526c}';
        result.putIfAbsent(key, () => 'course-${result.length % 8}');
      }
    }
    return result;
  }

  String courseLevel(Course c) {
    if (c.color != null) {
      final key = '${c.color}:${c.textColor ?? 0xff64526c}';
      return _courseColorMap[key] ?? 'course-0';
    }
    if (c.level.startsWith('course-') ||
        timetableAppearance.levelSets.any(
          (s) => s.levels.any((l) => l.id == c.level),
        )) {
      return c.level;
    }
    return 'course-${const ['normal', 'important', 'urgent'].indexOf(c.level).clamp(0, 2)}';
  }

  Appearance get timetableAppearance {
    final a = _deviceSettings['timetable'] == null
        ? (document.list.clone()..name = '课程表')
        : Appearance.fromJson(object(_deviceSettings['timetable']));
    if (a.levelSets.any(
      (s) => s.levels.any((l) => l.id.startsWith('course-')),
    )) {
      for (final set in a.levelSets.where(
        (s) => s.id == 'mist' || s.id == 'warm',
      )) {
        for (final level in set.levels) {
          if ((level.color.toARGB32() & 0x00ffffff) == 0x00e0d8f4) {
            level.color = const Color(0xffe4c49e)
                .withValues(alpha: level.color.a);
          }
        }
      }
      return a;
    }
    const colors = [
      0xffedc4d7,
      0xffc9c0ef,
      0xffa8d9eb,
      0xffa9dfd7,
      0xfff8dfa0,
      0xfff2c3a4,
      0xffe4c49e,
      0xffd3dfb0,
    ];
    final imported = _courseColorMap.keys
        .take(8)
        .map((key) => key.split(':').map(int.parse).toList())
        .toList();
    a.levelSets = [
      for (final entry in const {
        'mist': '柔彩',
        'warm': '浅彩',
        'gray': '素灰',
      }.entries)
        LevelSet(entry.key, entry.value, [
          for (var i = 0; i < 8; i++)
            Level(
              'course-$i',
              '颜色 ${i + 1}',
              entry.key == 'gray'
                  ? Color(0xffe7e8eb - i * 0x00020202)
                  : Color(i < imported.length ? imported[i][0] : colors[i])
                        .withValues(alpha: entry.key == 'warm' ? .55 : 1),
              Color(i < imported.length ? imported[i][1] : 0xff64526c),
            ),
        ]),
    ];
    if (!a.levelSets.any((s) => s.id == a.levelSetId)) a.levelSetId = 'mist';
    return a;
  }

  Future<void>? _preparingCourseColors;
  Future<void> prepareCourseColors() => _preparingCourseColors ??= (() async {
    if (_deviceSettings['courseColorMap'] != null) return;
    final mapping = _courseColorMap;
    await dispatch({
      'type': 'preferences',
      'profiles': {'timetable': timetableAppearance.toJson()},
      'courseColorMap': mapping,
    });
  })().whenComplete(() => _preparingCourseColors = null);
  Appearance get widgetAppearance => _deviceSettings['widgets'] == null
      ? Appearance(
          radius: 12,
          paletteId: 'widget',
          palettes: [
            Palette(
              'widget',
              '默认',
              const Color(0xffffffff),
              const Color(0xff292c32),
              document.list.palette.accent,
            ),
          ],
        )
      : Appearance.fromJson(object(_deviceSettings['widgets']));

  void _captureShared(Document shared) {
    _sharedStyles = {
      'list': shared.list.toJson(),
      'calendar': shared.calendar.toJson(),
      'reminders': shared.reminders.toJson(),
      'appearanceUpdated': shared.appearanceUpdated.toIso8601String(),
    };
  }

  Document _canonical(Document effective) {
    final copy = effective.clone();
    if (_sharedStyles.isNotEmpty) {
      copy.list = Appearance.fromJson(object(_sharedStyles['list']));
      copy.calendar = Appearance.fromJson(object(_sharedStyles['calendar']));
      copy.reminders = ReminderStyle.fromJson(
        object(_sharedStyles['reminders']),
      );
      copy.appearanceUpdated = DateTime.parse(
        _sharedStyles['appearanceUpdated'],
      );
    }
    return copy;
  }

  void _acceptShared(Document shared) {
    _separateOldRecords(shared);
    _captureShared(shared);
    document = shared;
    if (_deviceSettings['list'] != null) {
      document.list = Appearance.fromJson(object(_deviceSettings['list']));
    }
    if (_deviceSettings['calendar'] != null) {
      document.calendar = Appearance.fromJson(
        object(_deviceSettings['calendar']),
      );
    }
    if (_deviceSettings['reminders'] != null) {
      document.reminders = ReminderStyle.fromJson(
        object(_deviceSettings['reminders']),
      );
    }
  }

  Future<void> _loadDeviceSettings() async {
    _deviceSettings = await storage.read(_settingsKey) ?? {};
  }

  Map<String, dynamic>? account;
  bool local = false, ready = false, syncing = false;
  bool _signingIn = false;
  String? error;
  String _token = '';
  int revision = 0;
  int generation = 0;
  Future<void> _writes = Future.value();
  Timer? _timer;
  HttpServer? _ipc;
  Process? _calendar;
  Stopwatch? _calendarStarted;
  bool _openingCalendar = false;
  final String _ipcToken = base64UrlEncode(
    List.generate(32, (_) => Random.secure().nextInt(256)),
  );
  String? bindingTicket;
  void Function()? onDocumentChanged;
  Future<void> Function(ReminderStyle)? onReminderTest;
  Future<void> Function()? onFlushDrafts;
  final Map<String, JournalWeek> pendingJournals = {};
  final Map<String, int> pendingJournalVersions = {};
  int bufferJournal(JournalWeek week) {
    pendingJournals[week.key] = week;
    return pendingJournalVersions[week.key] =
        (pendingJournalVersions[week.key] ?? 0) + 1;
  }

  Future<void> flushDrafts() async {
    await onFlushDrafts?.call();
    for (final entry in pendingJournals.entries.toList()) {
      final version = pendingJournalVersions[entry.key] ?? 0;
      final snapshot = entry.value.clone();
      await dispatch({
        'type': 'journal',
        'week': entry.key,
        'value': snapshot.toJson(),
      });
      if ((pendingJournalVersions[entry.key] ?? 0) == version) {
        pendingJournals.remove(entry.key);
        pendingJournalVersions.remove(entry.key);
      }
    }
  }

  AppStore(
    this.storage, {
    this.peer,
    this.peerToken = '',
    this.api = const String.fromEnvironment(
      'NEEDTODO_API_URL',
      defaultValue: 'https://api.whatineedtodotoday.xyz',
    ),
    this.vault = const FlutterSecureStorage(),
    http.Client? httpClient,
  }) : client = httpClient ?? http.Client();
  bool get entered => !_signingIn && (local || account != null);
  bool get githubBound => (account?['githubLogin'] as String? ?? '').isNotEmpty;
  bool get canCloudSync => account != null && githubBound;
  String get _key => account == null
      ? 'local'
      : 'user-${base64UrlEncode(utf8.encode(account!['id'])).replaceAll('=', '')}';
  Future<void> load() async {
    if (peer != null) {
      await _refreshPeer();
      ready = true;
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        _refreshPeer().catchError((Object e) {
          setError('清单已关闭，请重新打开月历');
        });
      });
    } else {
      final prefs = await storage.read('session') ?? {};
      local = prefs['local'] == true;
      account = prefs['account'] == null ? null : object(prefs['account']);
      if (account != null) {
        try {
          _token = await vault.read(key: 'session') ?? '';
        } catch (_) {
          _token = '';
        }
        if (_token.isEmpty) account = null;
      }
      final saved = await storage.read(_key);
      _loadRecords(saved);
      await _loadDeviceSettings();
      try {
        if (saved != null) {
          _acceptShared(Document.fromJson(object(saved['document'] ?? saved)));
          revision = saved['revision'] ?? 0;
        }
      } catch (_) {
        setError('数据无法读取，已保留原文件');
      }
      if (saved == null) _acceptShared(Document());
      ready = true;
      _timer = Timer.periodic(const Duration(seconds: 45), (_) {
        if (canCloudSync) sync().catchError((Object e) => setError(e));
      });
    }
    notifyListeners();
    onDocumentChanged?.call();
    if (account != null && peer == null) {
      unawaited(
        refreshAccount()
            .then((_) => sync())
            .catchError((Object e) => setError(e)),
      );
    }
  }

  void Function(Object)? onDiagnostic;

  void setError(Object e) {
    onDiagnostic?.call(e);
    final message = userMessage(e);
    if (error == message) return;
    error = message;
    notifyListeners();
  }

  void clearNotificationError() {
    if (error?.startsWith('系统通知') != true && error != '提醒暂不可用，请检查系统通知权限') {
      return;
    }
    error = null;
    notifyListeners();
  }

  // Private per-profile activities never enter the shared document, reminders,
  // monthly plans or notification widgets. One atomic snapshot covers both lists.
  List<Todo> _records = const [];
  List<Todo> recordsFor(DateTime date) =>
      _records.where((r) => !r.deleted && r.date == dayKey(date)).toList()
        ..sort(compareTaskTime);

  Todo _asRecord(Todo t) => t.copy(
    done: false,
    clearReminder: true,
    updated: t.updated,
    parts: t.parts.map(_asRecord).toList(),
  );

  void _loadRecords(Map<String, dynamic>? saved) {
    final items = saved?['activityRecords'];
    _records = items is List
        ? items
              .map((raw) => _asRecord(Todo.fromJson(object(raw))))
              .where(
                (r) =>
                    !r.deleted &&
                    r.startMinute != null &&
                    r.courseId == null &&
                    r.scope == 'day',
              )
              .toList()
        : const [];
  }

  void _separateOldRecords(Document source) {
    if (account != null) return;
    // Only the old activity sheet assigned sheetColor. Never infer a history
    // entry from a normal task's time, text or picture alone.
    final legacy = source.tasks
        .where(
          (t) =>
              !t.deleted &&
              t.sheetColor != null &&
              t.courseId == null &&
              t.scope == 'day' &&
              t.startMinute != null &&
              t.reminder == null,
        )
        .toList();
    if (legacy.isEmpty) return;
    final seen = _records.map((t) => t.id).toSet();
    _records = [
      ..._records,
      ...legacy.where((t) => seen.add(t.id)).map(_asRecord),
    ];
    final moved = legacy.map((t) => t.id).toSet();
    source.tasks = source.tasks.where((t) => !moved.contains(t.id)).toList();
  }

  Future<void> _changeRecords(void Function(Document) change) {
    final key = _key;
    final op = _writes.then((_) async {
      if (key != _key || peer != null) throw Exception('记录已切换，请重新打开');
      final scratch = Document(tasks: [..._records]);
      change(scratch);
      final next = scratch.tasks.where((r) => !r.deleted).toList();
      await _persist(document, records: next);
      _records = next;
      notifyListeners();
    });
    _writes = op.catchError((Object _) {});
    return op;
  }

  Future<void> saveRecord(Todo record) => _changeRecords((scratch) {
    final index = scratch.tasks.indexWhere((r) => r.id == record.id);
    if (record.deleted) {
      if (index >= 0) scratch.tasks.removeAt(index);
      return;
    }
    _checkTimedTask(record);
    if (record.title.trim().isEmpty && record.images.isEmpty) {
      throw Exception('请写下活动或插入图片');
    }
    final value = _asRecord(record);
    if (index < 0) {
      scratch.tasks.add(value);
    } else {
      scratch.tasks[index] = value;
    }
  });

  Future<void> mergeRecords(List<Todo> records) => _changeRecords((scratch) {
    _mergeTasks(scratch, records.map(_taskRef).toList());
  });

  Future<void> splitRecord(Todo record) => _changeRecords((scratch) {
    _splitTask(scratch, _taskRef(record));
  });

  Future<void> _persist(
    Document next, {
    bool shared = false,
    List<Todo>? records,
  }) async {
    await storage.write(_key, {
      'activityRecords': (records ?? _records).map((r) => r.toJson()).toList(),
      'document': (shared ? next : _canonical(next)).toJson(),
      'revision': revision,
    });
  }

  Future<void> dispatch(Map<String, dynamic> action) async {
    if (peer != null) {
      final r = await client
          .post(
            peer!.resolve('/action'),
            headers: {
              'authorization': peerToken,
              'content-type': 'application/json',
            },
            body: jsonEncode(action),
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) throw Exception('保存失败，请重试');
      _applyPeerSnapshot(object(jsonDecode(r.body)));
      return;
    }
    if (action['type'] == 'testReminder') {
      if (onReminderTest == null) throw StateError('提醒服务未就绪');
      await onReminderTest!(
        action['reminders'] == null
            ? document.reminders.clone()
            : ReminderStyle.fromJson(object(action['reminders'])),
      );
      return;
    }
    final op = _writes.then((_) async {
      if (_sharedStyles.isEmpty) _captureShared(document);
      final next = document.clone();
      final settings = {..._deviceSettings};
      bool settingsOnly = false;
      switch (action['type']) {
        case 'mergeTasks':
          _mergeTasks(next, action['tasks'] as List<dynamic>);
        case 'splitTask':
          _splitTask(next, action['task']);
        case 'course':
          final course = Course.fromJson(object(action['value']));
          final index = next.courses.indexWhere((c) => c.id == course.id);
          if (index < 0) {
            next.courses.add(course);
          } else {
            next.courses[index] = course;
          }
        case 'journal':
          final key = action['week'] as String;
          final incoming = JournalWeek.fromJson(key, object(action['value']));
          next.journals[key] = next.journals[key] == null
              ? incoming
              : mergeJournalWeeks(incoming, next.journals[key]!);
        case 'dateHeader':
          next.dateHeaders[action['date'] as String] = DateHeaderStyle(
            color: action['color'] == null
                ? null
                : readColor(
                    action['color'],
                    next.calendar.palette.accent.withValues(alpha: 0),
                  ),
            updated: DateTime.now().toUtc(),
          );
        case 'toggleTask':
          final occurrence = object(action['occurrence']);
          final date = DateTime.tryParse(occurrence['date'] ?? '');
          if ((action['id'] as String).startsWith('course:') && date != null) {
            final task = courseSchedule(
              next,
              date,
              DateTime(date.year, date.month, date.day + 1),
            ).where((t) => t.id == action['id']).firstOrNull;
            if (task != null) {
              next.tasks.removeWhere((t) => t.id == task.id);
              next.tasks.add(
                Todo(
                  id: task.id,
                  courseId: task.courseId,
                  title: task.title,
                  date: task.date,
                  category: '课程',
                  done: !task.done,
                ),
              );
            }
          } else {
            final index = next.tasks.indexWhere(
              (t) => t.id == action['id'] && !t.deleted,
            );
            if (index >= 0) {
              next.tasks[index] = next.tasks[index].copy(
                done: !next.tasks[index].done,
              );
            }
          }
        case 'task':
          final task = Todo.fromJson(object(action['task']));
          final index = next.tasks.indexWhere((t) => t.id == task.id);
          if (index < 0) {
            next.tasks.add(task);
          } else {
            if (next.tasks[index].deleted && !task.deleted) {
              throw Exception('日程已删除或合并，请重新选择');
            }
            next.tasks[index] = task;
          }
        case 'appearance':
          settingsOnly = true;
          final appearance = Appearance.fromJson(object(action['value']))
            ..updated = DateTime.now().toUtc();
          if (action['layout'] == 'timetable') {
            settings['timetable'] = appearance.toJson();
          } else if (action['layout'] == 'calendar') {
            next.calendar = appearance;
            settings['calendar'] = appearance.toJson();
          } else {
            next.list = appearance;
            settings['list'] = appearance.toJson();
          }
          next.appearanceUpdated = DateTime.now().toUtc();
        case 'preferences':
          settingsOnly = true;
          final profiles = object(action['profiles']);
          for (final entry in profiles.entries) {
            final appearance = Appearance.fromJson(object(entry.value))
              ..updated = DateTime.now().toUtc();
            if (entry.key == 'calendar') next.calendar = appearance;
            if (entry.key == 'list') next.list = appearance;
            settings[entry.key] = appearance.toJson();
          }
          if (profiles.isNotEmpty) {
            next.appearanceUpdated = DateTime.now().toUtc();
          }
          if (action['reminders'] != null) {
            next.reminders = ReminderStyle.fromJson(object(action['reminders']))
              ..updated = DateTime.now().toUtc();
            settings['reminders'] = next.reminders.toJson();
          }
          if (action['courseColorMap'] != null) {
            settings['courseColorMap'] = object(action['courseColorMap']);
          }
          if (action['courseGrid'] != null) {
            settings['courseGrid'] = CourseGrid.fromJson(
              object(action['courseGrid']),
            ).toJson();
          }
          if (action['widgets'] != null) {
            settings['widgets'] = Appearance.fromJson(object(action['widgets']))
                .toJson();
          }
        case 'holiday':
          final h = Holiday.fromJson(object(action['value']));
          next.holidays.removeWhere((e) => e.id == h.id);
          next.holidays.add(h);
        default:
          throw Exception('未知操作');
      }
      if (settingsOnly) {
        await storage.write(_settingsKey, settings);
        _deviceSettings = settings;
      } else {
        await _persist(next);
      }
      document = next;
      generation++;
      notifyListeners();
      if (action['type'] != 'journal') onDocumentChanged?.call();
    });
    _writes = op.catchError((Object _) {});
    return op;
  }

  Future<void> toggleTask(Todo task) => dispatch({
    'type': 'toggleTask',
    'id': task.id,
    'occurrence': {'date': task.date},
  });

  Future<void> saveTask(Todo task) =>
      dispatch({'type': 'task', 'task': task.toJson()});
  Future<void> mergeTasks(List<Todo> tasks) =>
      dispatch({'type': 'mergeTasks', 'tasks': tasks.map(_taskRef).toList()});
  Future<void> splitTask(Todo task) =>
      dispatch({'type': 'splitTask', 'task': _taskRef(task)});
  Future<void> saveAppearance(String layout, Appearance value) => dispatch({
    'type': 'appearance',
    'layout': layout,
    'value': value.toJson(),
  });
  Future<void> enterLocal() async {
    await _writes;
    final saved = await storage.read('local');
    final next = saved == null
        ? Document()
        : Document.fromJson(object(saved['document'] ?? saved));
    await storage.write('session', {'local': true});
    account = null;
    local = true;
    revision = 0;
    _loadRecords(saved);
    await _loadDeviceSettings();
    _acceptShared(next);
    generation++;
    notifyListeners();
    onDocumentChanged?.call();
  }

  Future<Map<String, dynamic>> request(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final base = Uri.tryParse(api);
    if (base == null || !base.hasAuthority) throw Exception('账号服务暂未开放，可使用本机模式');
    if (base.scheme != 'https' &&
        !['127.0.0.1', 'localhost', '10.0.2.2'].contains(base.host)) {
      throw Exception('账号服务需要 HTTPS');
    }
    final uri = Uri.parse('${api.replaceFirst(RegExp(r'/$'), '')}$path');
    final encoded = body == null ? null : jsonEncode(body);
    final bearer = _token;
    final retryable =
        method == 'GET' || (method == 'PUT' && path == '/v2/sync');
    http.Response? received;
    for (var attempt = 0; attempt < (retryable ? 3 : 1); attempt++) {
      final abort = Completer<void>();
      final req = http.AbortableRequest(method, uri, abortTrigger: abort.future)
        ..headers.addAll({
          'content-type': 'application/json',
          if (bearer.isNotEmpty) 'authorization': 'Bearer $bearer',
        })
        ..persistentConnection = attempt == 0;
      if (encoded != null) req.body = encoded;
      try {
        // The deadline includes the entire response body, not just its headers.
        received =
            await (() async => http.Response.fromStream(
              await client.send(req),
            ))().timeout(
              Duration(seconds: path == '/v2/sync' ? 45 : 20),
              onTimeout: () {
                if (!abort.isCompleted) abort.complete();
                throw TimeoutException('Account response timed out');
              },
            );
        if (retryable &&
            [502, 503, 504].contains(received.statusCode) &&
            attempt < 2) {
          await Future<void>.delayed(
            Duration(milliseconds: 400 * (attempt + 1)),
          );
          continue;
        }
        break;
      } on HandshakeException catch (e) {
        onDiagnostic?.call(e);
        throw Exception('安全连接暂时无法建立，请稍后重试；本机数据已保留');
      } on http.ClientException {
        if (!retryable || attempt == 2) throw Exception('网络连接中断，请稍后重试；本机数据已保留');
      } on SocketException {
        if (!retryable || attempt == 2) {
          throw Exception('无法连接账号服务，请检查网络；本机数据已保留');
        }
      } on TimeoutException {
        if (!retryable || attempt == 2) throw Exception('同步连接超时，请稍后重试；本机数据已保留');
      }
      await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
    }
    final response = received!;
    final result = object(jsonDecode(response.body));
    if (response.statusCode == 409 && path == '/v2/sync') {
      return {...result, 'conflict': true};
    }
    if (response.statusCode >= 400) {
      throw Exception(result['message'] ?? '连接失败，请稍后再试');
    }
    return result;
  }

  Future<void> authenticate(
    String username,
    String password,
    bool register,
  ) async {
    await flushDrafts();
    final previousRecords = _records;
    final previousAccount = account,
        previousToken = _token,
        previousDocument = document,
        previousLocal = local,
        previousRevision = revision,
        previousSettings = _deviceSettings,
        previousShared = _sharedStyles;
    _signingIn = true;
    try {
      final result = await request(
        'POST',
        register ? '/v2/auth/register' : '/v2/auth/login',
        {'username': username, 'password': password},
      );
      final token = result['token'];
      final user = object(result['account']);
      if (token is! String || user['id'] is! String) throw Exception('登录响应无效');
      await _writes;
      account = user;
      _token = token;
      local = false;
      revision = 0;
      generation++;
      final saved = await storage.read(_key);
      _loadRecords(saved);
      await _loadDeviceSettings();
      _acceptShared(
        saved == null
            ? Document()
            : Document.fromJson(object(saved['document'])),
      );
      revision = saved?['revision'] ?? 0;
      await sync();
      await vault.write(key: 'session', value: token);
      await storage.write('session', {'local': false, 'account': user});
    } catch (_) {
      account = previousAccount;
      _token = previousToken;
      _records = previousRecords;
      document = previousDocument;
      local = previousLocal;
      revision = previousRevision;
      _deviceSettings = previousSettings;
      _sharedStyles = previousShared;
      rethrow;
    } finally {
      _signingIn = false;
      notifyListeners();
      onDocumentChanged?.call();
    }
  }

  Future<void> logout() async {
    await flushDrafts();
    if (peer != null) throw Exception('请在清单中退出账号');
    _calendar?.kill();
    _calendar = null;
    bindingTicket = null;
    if (_token.isNotEmpty) {
      try {
        await request('POST', '/v2/auth/logout');
      } catch (_) {}
    }
    await _writes;
    await vault.delete(key: 'session');
    await storage.write('session', {'local': false});
    _token = '';
    account = null;
    local = false;
    document = Document();
    _records = const [];
    _deviceSettings = {};
    _sharedStyles = {};
    generation++;
    notifyListeners();
    onDocumentChanged?.call();
  }

  Future<void> sync() async {
    if (!canCloudSync || syncing || peer != null) return;
    final uid = account!['id'];
    syncing = true;
    notifyListeners();
    try {
      var remote = await request('GET', '/v2/sync');
      if (remote['document'] != null) {
        final download = _writes.then((_) async {
          if (account?['id'] != uid) return;
          final next = mergeDocuments(
            _canonical(document),
            Document.fromJson(object(remote['document'])),
          );
          final previousRevision = revision;
          revision = remote['revision'];
          try {
            await _persist(next, shared: true);
          } catch (_) {
            revision = previousRevision;
            rethrow;
          }
          _acceptShared(next);
          generation++;
          if (error?.contains('连接') == true || error?.contains('同步') == true) {
            error = null;
          }
          notifyListeners();
          onDocumentChanged?.call();
        });
        _writes = download.catchError((Object _) {});
        await download;
      }
      for (var attempt = 0; attempt < 4; attempt++) {
        if (account?['id'] != uid) return;
        final sentGeneration = generation;
        final merged = remote['document'] == null
            ? _canonical(document)
            : mergeDocuments(
                _canonical(document),
                Document.fromJson(object(remote['document'])),
              );
        if (remote['document'] != null &&
            jsonEncode(merged.toJson()) ==
                jsonEncode(
                  Document.fromJson(object(remote['document'])).toJson(),
                )) {
          revision = remote['revision'];
          if (error?.contains('连接') == true || error?.contains('同步') == true) {
            error = null;
          }
          return;
        }
        final response = await request('PUT', '/v2/sync', {
          'revision': remote['revision'],
          'document': merged.toJson(),
        });
        if (response['conflict'] == true) {
          remote = response;
          continue;
        }
        if (account?['id'] != uid) return;
        final commit = _writes.then((_) async {
          if (account?['id'] != uid) return;
          final next = sentGeneration == generation
              ? merged
              : mergeDocuments(_canonical(document), merged);
          final previousRevision = revision;
          revision = response['revision'];
          try {
            await _persist(next, shared: true);
          } catch (_) {
            revision = previousRevision;
            rethrow;
          }
          _acceptShared(next);
          generation++;
          notifyListeners();
          onDocumentChanged?.call();
        });
        _writes = commit.catchError((Object _) {});
        await commit;
        return;
      }
      throw Exception('同步繁忙，请稍后重试');
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  Future<void> refreshAccount() async {
    if (account == null || peer != null) return;
    final uid = account!['id'];
    final result = await request('GET', '/v2/account');
    if (account?['id'] != uid) return;
    account = object(result['account']);
    await storage.write('session', {'local': false, 'account': account});
    notifyListeners();
  }

  Future<void> bindGithub() async {
    if (account == null) return;
    final r = await request('POST', '/v2/github/bind');
    bindingTicket = r['ticket'];
    if (!await launchUrl(
      Uri.parse(r['url']),
      mode: LaunchMode.externalApplication,
    )) {
      throw Exception('无法打开浏览器');
    }
    final uid = account!['id'];
    for (var i = 0; i < 120; i++) {
      await Future<void>.delayed(const Duration(seconds: 3));
      if (account?['id'] != uid || bindingTicket != r['ticket']) return;
      final status = await request('POST', '/v2/github/status', {
        'ticket': r['ticket'],
      });
      if (status['status'] == 'failed') throw Exception('GitHub 绑定失败');
      if (status['status'] == 'complete') {
        account = object(status['account']);
        await storage.write('session', {'local': false, 'account': account});
        bindingTicket = null;
        notifyListeners();
        await sync();
        return;
      }
    }
    throw Exception('授权已超时');
  }

  Future<Map<String, dynamic>> startRecovery() async {
    final result = await request('POST', '/v2/github/recover');
    if (!await launchUrl(
      Uri.parse(result['url']),
      mode: LaunchMode.externalApplication,
    )) {
      throw Exception('无法打开浏览器');
    }
    return result;
  }

  Future<Map<String, dynamic>> recoveryStatus(String ticket) =>
      request('POST', '/v2/github/recovery-status', {'ticket': ticket});

  Future<void> openCalendar({bool recover = false}) async {
    if (!Platform.isWindows || !entered || _openingCalendar) return;
    _openingCalendar = true;
    try {
      final existing = _calendar;
      if (existing != null) {
        bool alive = !recover;
        if (alive && (_calendarStarted?.elapsed.inSeconds ?? 10) >= 10) {
          try {
            alive =
                await native.invokeMethod<bool>(
                  'calendarAlive',
                  existing.pid,
                ) ??
                true;
          } on MissingPluginException {
            /* Keep compatibility with the previous runner. */
          }
        }
        if (alive) {
          calendarOpenSignal++;
          return;
        }
        existing.kill();
        await existing.exitCode.timeout(const Duration(seconds: 2));
        _calendar = null;
        recover = true;
      }
      _ipc ??= await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..listen(_handlePeer);
      _calendar = await Process.start(Platform.resolvedExecutable, [
        '--calendar',
        '${_ipc!.port}',
        _ipcToken,
        if (recover) '--calendar-safe',
      ]);
      _calendarStarted = Stopwatch()..start();
      final child = _calendar!;
      _calendar!.stdout.drain<void>();
      _calendar!.stderr.drain<void>();
      child.exitCode.then((_) {
        if (identical(_calendar, child)) _calendar = null;
      });
    } finally {
      _openingCalendar = false;
    }
  }

  int calendarOpenSignal = 0;
  int remoteOpenSignal = 0;
  Map<String, dynamic> get snapshot => {
    'document': document.toJson(),
    'courseGrid': courseGrid.toJson(),
    'courseAppearance': timetableAppearance.toJson(),
    'courseColorMap': _courseColorMap,
    'local': local,
    'account': account,
    'signal': calendarOpenSignal,
    'generation': generation,
  };
  Future<void> _handlePeer(HttpRequest req) async {
    try {
      if (req.headers.value('authorization') != _ipcToken) {
        req.response.statusCode = 403;
        return;
      }
      if (req.method == 'POST' && req.uri.path == '/action') {
        final bytes = await utf8.decoder.bind(req).join();
        if (bytes.length > 24000000) throw Exception();
        await dispatch(object(jsonDecode(bytes)));
      }
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(snapshot));
    } catch (_) {
      req.response.statusCode = 400;
    } finally {
      await req.response.close();
    }
  }

  bool _refreshing = false;
  Future<void> _refreshPeer() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final r = await client
          .get(peer!, headers: {'authorization': peerToken})
          .timeout(const Duration(seconds: 4));
      if (r.statusCode != 200) throw Exception();
      _applyPeerSnapshot(object(jsonDecode(r.body)));
    } finally {
      _refreshing = false;
    }
  }

  int _peerGeneration = -1;
  void _applyPeerSnapshot(Map<String, dynamic> snapshot) {
    final incoming = snapshot['generation'] as int? ?? 0;
    // A polling GET can finish after a newer action response.
    if (incoming < _peerGeneration) return;
    final signal = snapshot['signal'] as int? ?? 0;
    final changed = incoming != _peerGeneration;
    final recovered = error == '清单已关闭，请重新打开月历';
    if (!changed && signal == remoteOpenSignal && !recovered) return;
    if (changed) {
      document = Document.fromJson(object(snapshot['document']));
      _deviceSettings['courseGrid'] = snapshot['courseGrid'];
      _deviceSettings['timetable'] = snapshot['courseAppearance'];
      _deviceSettings['courseColorMap'] = snapshot['courseColorMap'];
      local = snapshot['local'] == true;
      account = snapshot['account'] == null
          ? null
          : object(snapshot['account']);
      _peerGeneration = incoming;
    }
    remoteOpenSignal = signal;
    if (recovered) error = null;
    notifyListeners();
  }

  Future<void> shutdown() async {
    await flushDrafts();
    _timer?.cancel();
    _calendar?.kill();
    await _writes;
    await storage.flush();
    await _ipc?.close(force: true);
    client.close();
  }
}
