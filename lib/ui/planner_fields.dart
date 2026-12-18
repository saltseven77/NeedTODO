import 'dart:convert';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../model.dart';
import 'components.dart';
import 'settings.dart' show decodePhoto;

const _step = 10;

/// Preserve original values until the user explicitly edits the time. Only
/// picker results and new tasks are quantized, including the last 23:50 slot.
(int, int) plannerInterval(int? start, int? end) {
  final from = ((start ?? 540).clamp(0, 1439) ~/ _step) * _step;
  final until = (((end ?? from + _step) + _step - 1) ~/ _step * _step).clamp(
    from + _step,
    1440,
  );
  return (from, until);
}

class PlannerTimeFields extends StatelessWidget {
  final int start;
  final int? end;
  final void Function(int, int) onChanged;
  const PlannerTimeFields({
    super.key,
    required this.start,
    required this.end,
    required this.onChanged,
  });

  Future<void> pick(BuildContext context, bool isEnd) async {
    final (from, until) = plannerInterval(start, end);
    final minute = await showDialog<int>(
      context: context,
      builder: (_) => _TimeGrid(
        initial: isEnd ? until : from,
        min: isEnd ? from + _step : 0,
        max: isEnd ? 1440 : 1440 - _step,
        isEnd: isEnd,
      ),
    );
    if (!context.mounted || minute == null) return;
    if (isEnd) {
      onChanged(from, minute);
    } else {
      onChanged(minute, math.min(1440, minute + until - from));
    }
  }

  Widget field(BuildContext context, bool isEnd) {
    final minute = isEnd ? end : start;
    final label = isEnd ? '结束' : '开始';
    return TextButton(
      key: ValueKey(isEnd ? 'planner-end' : 'planner-start'),
      onPressed: () => pick(context, isEnd),
      style: TextButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: ink,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 11, color: muted)),
                Text(
                  minute == null ? '未设置' : minuteLabel(minute),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const Icon(CupertinoIcons.clock, size: 16, color: blue),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (from, until) = plannerInterval(start, end);
    final oldTime = start != from || end != until;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (_, box) {
              if (box.maxWidth < 224 ||
                  MediaQuery.textScalerOf(context).scale(17) > 22) {
                return Column(
                  children: [
                    field(context, false),
                    const SizedBox(height: 8),
                    field(context, true),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: field(context, false)),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(
                      CupertinoIcons.arrow_right,
                      size: 14,
                      color: muted,
                    ),
                  ),
                  Expanded(child: field(context, true)),
                ],
              );
            },
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final entry in const {
                10: '10分',
                30: '30分',
                60: '1小时',
                0: '到24:00',
              }.entries)
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(36, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(fontSize: 12),
                  ),
                  onPressed: from + entry.key > 1440
                      ? null
                      : () => onChanged(
                          from,
                          entry.key == 0 ? 1440 : from + entry.key,
                        ),
                  child: Text(entry.value),
                ),
              if (!oldTime)
                Text(
                  '共 ${until - from} 分钟',
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
            ],
          ),
          if (oldTime)
            const Text(
              '沿用原时间。调整后按 10 分钟对齐。',
              style: TextStyle(fontSize: 11, color: muted),
            ),
        ],
      ),
    );
  }
}

/// With 24:00 separate, the remaining grid has exactly 24 hours by 6 slots.
class _TimeGrid extends StatefulWidget {
  final int initial, min, max;
  final bool isEnd;
  const _TimeGrid({
    required this.initial,
    required this.min,
    required this.max,
    required this.isEnd,
  });

  @override
  State<_TimeGrid> createState() => _TimeGridState();
}

class _TimeGridState extends State<_TimeGrid> {
  late int hour = math.min(23, widget.initial ~/ 60);

  Widget grid({required bool hours}) => LayoutBuilder(
    builder: (_, box) {
      final columns = box.maxWidth < 218 ? 4 : 6;
      return Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (var i = 0; i < (hours ? 24 : 6); i++)
            SizedBox(
              width: (box.maxWidth - (columns - 1) * 4) / columns,
              child: slot(i, hours),
            ),
        ],
      );
    },
  );

  Widget slot(int index, bool hours) {
    final minute = hours ? index * 60 : hour * 60 + index * _step;
    final enabled =
        minute <= widget.max && minute + (hours ? 50 : 0) >= widget.min;
    final selected =
        enabled && (hours ? index == hour : minute == widget.initial);
    final label = (hours ? index : index * _step).toString().padLeft(2, '0');
    return TextButton(
      key: ValueKey(hours ? 'hour-$label' : 'minute-$label'),
      style: TextButton.styleFrom(
        foregroundColor: selected ? Colors.white : ink,
        backgroundColor: selected ? blue : const Color(0xfff2f4f6),
        minimumSize: const Size(32, 38),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      onPressed: !enabled
          ? null
          : () {
              if (hours) {
                setState(() => hour = index);
              } else {
                Navigator.pop(context, minute);
              }
            },
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(14),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    backgroundColor: Colors.white,
    child: SizedBox(
      width: 332,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.isEnd ? '选择结束时间' : '选择开始时间',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭时间选择',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(CupertinoIcons.xmark, size: 16),
                ),
              ],
            ),
            const Text('小时', style: TextStyle(color: muted, fontSize: 12)),
            const SizedBox(height: 6),
            grid(hours: true),
            const SizedBox(height: 16),
            Text(
              '${hour.toString().padLeft(2, '0')} 时 · 选择分钟',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 6),
            grid(hours: false),
            if (widget.isEnd) ...[
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: () => Navigator.pop(context, 1440),
                icon: const Icon(CupertinoIcons.moon, size: 16),
                label: const Text('当天结束 · 24:00'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

const _maxInput = 8 * 1024 * 1024;
const _maxOutput = 384 * 1024;
const _maxImages = 6;

/// Decode and downsample off the UI isolate. A new RGB canvas keeps the
/// corrected pixels, flattens transparency on white and omits EXIF/GPS data.
String encodePlannerPhoto(Uint8List bytes) {
  if (bytes.length > _maxInput) throw const FormatException('每张图片最大 8 MB');
  if (bytes.length < 12) throw const FormatException('图片为空或文件不完整');
  final source = img.bakeOrientation(decodePhoto(bytes));
  for (final edge in const [1440, 1080, 768, 512]) {
    final scale = math.min(1.0, edge / math.max(source.width, source.height));
    final resized = scale == 1
        ? source
        : img.copyResize(
            source,
            width: math.max(1, (source.width * scale).round()),
            height: math.max(1, (source.height * scale).round()),
            interpolation: img.Interpolation.average,
          );
    final canvas = img.Image(width: resized.width, height: resized.height);
    img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(canvas, resized);
    final encoded = img.encodeJpg(canvas, quality: edge == 1440 ? 88 : 80);
    if (encoded.length <= _maxOutput) {
      return 'data:image/jpeg;base64,${base64Encode(encoded)}';
    }
  }
  throw const FormatException('压缩后仍过大，请换一张图片');
}

class PlannerPhotos extends StatefulWidget {
  final List<String> images;
  final ValueChanged<List<String>> onChanged;
  final ValueChanged<bool> onBusy;
  final bool enabled;
  const PlannerPhotos({
    super.key,
    required this.images,
    required this.onChanged,
    required this.onBusy,
    this.enabled = true,
  });

  @override
  State<PlannerPhotos> createState() => _PlannerPhotosState();
}

class _PlannerPhotosState extends State<PlannerPhotos> {
  bool loading = false;
  String? error;

  Future<void> pick() async {
    if (loading || !widget.enabled) return;
    setState(() {
      loading = true;
      error = null;
    });
    widget.onBusy(true);
    try {
      final files = await FilePicker.pickFiles(type: FileType.image);
      if (!mounted || files.isEmpty) return;
      final next = [...widget.images];
      final errors = <String>{};
      for (final file in files) {
        if (next.length >= _maxImages) {
          errors.add('每条日程最多添加 $_maxImages 张图片，其余已跳过');
          break;
        }
        try {
          if ((await file.length() ?? 0) > _maxInput) {
            throw const FormatException('已跳过超过 8 MB 的图片');
          }
          final photo = await compute(
            encodePlannerPhoto,
            await file.readAsBytes(),
          );
          if (!mounted) return;
          next.add(photo);
        } on FormatException catch (e) {
          errors.add(e.message);
        } catch (_) {
          errors.add('部分图片无法读取，请选择 JPG 或 PNG 图片');
        }
      }
      if (!mounted) return;
      if (next.length != widget.images.length) widget.onChanged(next);
      if (errors.isNotEmpty) error = errors.join('。');
    } catch (_) {
      error = '无法打开图片选择器，请重试';
    } finally {
      if (mounted) {
        setState(() => loading = false);
        widget.onBusy(false);
      }
    }
  }

  Widget thumbnail(int index) {
    final data = imageBytes(widget.images[index]);
    final name = '第 ${index + 1} 张图片';
    const broken = Center(
      child: Icon(Icons.broken_image_outlined, color: muted),
    );
    return SizedBox.square(
      dimension: 84,
      child: Stack(
        children: [
          Positioned.fill(
            top: 5,
            right: 5,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Tooltip(
                message: '查看$name',
                child: InkWell(
                  onTap: data == null
                      ? null
                      : () => showDialog<void>(
                          context: context,
                          builder: (context) => Dialog.fullscreen(
                            backgroundColor: Colors.black,
                            child: SafeArea(
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  InteractiveViewer(
                                    maxScale: 6,
                                    child: Image.memory(
                                      data,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, _, _) => broken,
                                    ),
                                  ),
                                  Positioned(
                                    top: 10,
                                    right: 10,
                                    child: IconButton.filled(
                                      tooltip: '关闭预览',
                                      style: IconButton.styleFrom(
                                        backgroundColor: Colors.black54,
                                        foregroundColor: Colors.white,
                                      ),
                                      icon: const Icon(CupertinoIcons.xmark),
                                      onPressed: () => Navigator.pop(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                  child: data == null
                      ? broken
                      : Image.memory(
                          data,
                          cacheWidth: 208,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => broken,
                        ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: IconButton.filled(
              tooltip: '移除$name',
              style: IconButton.styleFrom(
                minimumSize: const Size.square(28),
                backgroundColor: Colors.black54,
                foregroundColor: Colors.white,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.zero,
              ),
              icon: const Icon(CupertinoIcons.xmark, size: 14),
              onPressed: loading || !widget.enabled
                  ? null
                  : () {
                      setState(() => error = null);
                      widget.onChanged([...widget.images]..removeAt(index));
                    },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              widget.images.isEmpty ? '图片' : '图片 · ${widget.images.length} 张',
              style: const TextStyle(fontSize: 12, color: ink),
            ),
          ),
          TextButton.icon(
            onPressed:
                !widget.enabled || loading || widget.images.length >= _maxImages
                ? null
                : pick,
            icon: const Icon(CupertinoIcons.photo_on_rectangle, size: 17),
            label: Text(loading ? '处理中…' : '插入图片'),
          ),
        ],
      ),
      if (loading) const LinearProgressIndicator(minHeight: 2),
      if (widget.images.isNotEmpty)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < widget.images.length; i++) thumbnail(i),
          ],
        ),
      if (error != null)
        Text(
          error!,
          style: const TextStyle(fontSize: 12, color: Colors.redAccent),
        ),
    ],
  );
}
