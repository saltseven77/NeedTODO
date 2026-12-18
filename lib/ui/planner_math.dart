import 'dart:math' as math;

import '../model.dart';

/// Local wall-clock minutes, with a right-open end. No DateTime rolls into tomorrow.
typedef DayRange = ({int start, int end});

const slotMinutes = 10;
const slotsPerDay = 1440 ~/ slotMinutes;

int slotAt(double y, double height) =>
    (y / height * slotsPerDay).floor().clamp(0, slotsPerDay - 1);

DayRange rangeBetween(int anchor, int cursor) => (
  start: math.min(anchor, cursor) * slotMinutes,
  end: (math.max(anchor, cursor) + 1) * slotMinutes,
);
DayRange taskRange(Todo task) {
  final start = task.startMinute!.clamp(0, 1439);
  return (
    start: start,
    end: (task.endMinute ?? start + 1).clamp(start + 1, 1440),
  );
}

int occupiedMinutes(Iterable<Todo> tasks) {
  final times =
      tasks.where((t) => t.startMinute != null).map(taskRange).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
  var through = 0, total = 0;
  for (final time in times) {
    total += math.max(0, time.end - math.max(time.start, through));
    through = math.max(through, time.end);
  }
  return total;
}

enum ActivityDrag { move, start, end }

/// Calculate total displacement from the original grab point, never per frame.
DayRange shiftActivity(DayRange source, ActivityDrag kind, int slots) {
  if (slots == 0) return source;
  final delta = slots * slotMinutes;
  final start = source.start, end = source.end;
  switch (kind) {
    case ActivityDrag.move:
      final by = delta.clamp(-start, 1440 - end);
      return (start: start + by, end: end + by);
    case ActivityDrag.start:
      return (
        start: (start + delta).clamp(0, math.max(0, end - slotMinutes)),
        end: end,
      );
    case ActivityDrag.end:
      return (
        start: start,
        end: (end + delta).clamp(math.min(1440, start + slotMinutes), 1440),
      );
  }
}

/// Keep a short event tappable, even in the last minute of the day.
/// Lay out by *visible* rectangles so inflated hit areas never hide neighbours.
class AppointmentBox {
  final Todo task;
  final double top, bottom;
  int column = 0, columns = 1;
  AppointmentBox(this.task, this.top, this.bottom);

  static List<AppointmentBox> arrange(
    List<Todo> tasks,
    double height, {
    double? minHeight,
  }) {
    final boxes = <AppointmentBox>[];
    for (final task in tasks) {
      if (task.startMinute == null) continue;
      final span = taskRange(task);
      final minSize = minHeight ?? math.min(33.0, height / slotsPerDay);
      final top = math.min(height - minSize, span.start * height / 1440);
      boxes.add(
        AppointmentBox(
          task,
          top,
          math.max(top + minSize, span.end * height / 1440),
        ),
      );
    }
    boxes.sort((a, b) {
      final byTop = a.top.compareTo(b.top);
      return byTop == 0 ? compareTaskTime(a.task, b.task) : byTop;
    });
    final ends = <double>[];
    int first = 0;
    double edge = 0;
    void close(int index) {
      for (var i = first; i < index; ++i) {
        boxes[i].columns = ends.length;
      }
      ends.clear();
      first = index;
    }

    for (var i = 0; i < boxes.length; ++i) {
      final box = boxes[i];
      if (box.top >= edge) close(i);
      final available = ends.indexWhere((end) => end <= box.top);
      box.column = available == -1 ? ends.length : available;
      if (available == -1) {
        ends.add(box.bottom);
      } else {
        ends[available] = box.bottom;
      }
      edge = math.max(edge, box.bottom);
    }
    close(boxes.length);
    return boxes;
  }
}
