import 'package:flutter/material.dart';

import '../model.dart';
export 'day_planner.dart';

class TaskProgress extends StatelessWidget {
  final List<Todo> tasks;
  final Color color;
  final bool showCounts;
  const TaskProgress({
    super.key,
    required this.tasks,
    required this.color,
    this.showCounts = true,
  });
  @override
  Widget build(BuildContext context) {
    final done = tasks.where((t) => t.done).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
      child: Row(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: tasks.isEmpty ? 0 : done / tasks.length,
                minHeight: 3,
                color: color,
                backgroundColor: color.withValues(alpha: .12),
              ),
            ),
          ),
          if (showCounts) const SizedBox(width: 12),
          if (showCounts)
            Text(
              '$done / ${tasks.length}',
              style: TextStyle(fontSize: 11, color: color),
            ),
        ],
      ),
    );
  }
}
