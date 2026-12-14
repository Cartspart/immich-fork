import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Uint8List;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/video_edit/data/video_edit_channel.dart';
import 'package:immich_mobile/fork/video_edit/data/video_edit_prefs_store.dart';
import 'package:immich_mobile/fork/video_edit/data/video_edit_service.dart';
import 'package:immich_mobile/fork/video_edit/logic/video_edit_logic.dart';
import 'package:immich_mobile/fork/video_edit/model/video_edit_models.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:native_video_player/native_video_player.dart';

// Plain English strings on purpose: keeps the fork out of the translation files (see fork/FORK_CHANGES.md).

/// Trim the ends and crop the frame of one video. Opened from the viewer's three-dot menu.
class VideoEditorPage extends ConsumerStatefulWidget {
  final BaseAsset asset;

  const VideoEditorPage({super.key, required this.asset});

  @override
  ConsumerState<VideoEditorPage> createState() => _VideoEditorPageState();
}

enum _Aspect { original, square, fourThree, sixteenNine, nineSixteen }

/// Distance in logical pixels within which a touch grabs an edge or corner of the crop frame.
const double _grab = 30;

/// Space around the video inside the preview area so the crop frame can be dragged to the very edge of the picture.
const double _edgeBuffer = 24;

class _VideoEditorPageState extends ConsumerState<VideoEditorPage> {
  EditSource? _source;
  EditVideoInfo? _info;
  String? _error;
  double _loadProgress = 0;

  NativeVideoPlayerController? _player;
  RangeValues _range = const RangeValues(0, 1);
  CropRect _crop = CropRect.full;
  _Aspect? _aspect = _Aspect.original;
  bool _toHevc = false;
  bool _playing = false;

  // Exact preview frame for the trim handles (the player alone only seeks to the nearest keyframe).
  Uint8List? _frame;
  int? _pendingFrameMs;
  bool _frameInFlight = false;

  bool _busy = false;
  double _exportProgress = 0;
  String _stage = 'Exporting';
  String _processNote = '';

  late final VideoEditService _service;
  bool _prepared = false;

  @override
  void initState() {
    super.initState();
    _service = ref.read(videoEditServiceProvider);
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(VideoEditChannel.cancel());
    // The downloaded video stays cached for a few minutes (editing it again reuses it), then it is removed.
    if (_prepared) _service.release();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final service = ref.read(videoEditServiceProvider);
      final source = await service.prepare(widget.asset, onProgress: (p) => setState(() => _loadProgress = p));
      _prepared = true;
      if (!mounted) {
        service.release();
        return;
      }
      final info = await VideoEditChannel.probe(source.file.path);
      if (info.durationMs <= 0 || info.width <= 0) {
        throw 'This video cannot be edited';
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _source = source;
        _info = info;
        _range = RangeValues(0, info.durationMs.toDouble());
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    }
  }

  Future<void> _initPlayer(NativeVideoPlayerController c) async {
    _player = c;
    final source = await VideoSource.init(path: _source!.file.uri.toString(), type: VideoSourceType.file);
    await c.loadVideoSource(source);
    await c.setVolume(1);
  }

  EditPlan get _plan => EditPlan(
    segments: [TrimSegment(_range.start.round(), _range.end.round())],
    crop: _crop.isFull ? CropRect.full : _crop.snapped(_info!.width, _info!.height),
    toHevc: _toHevc,
  );

  void _requestFrame(num ms) {
    _pendingFrameMs = ms.round().clamp(0, _info!.durationMs - 1);
    if (_frameInFlight) {
      return;
    }
    _frameInFlight = true;
    unawaited(() async {
      try {
        while (_pendingFrameMs != null && mounted) {
          final at = _pendingFrameMs!;
          _pendingFrameMs = null;
          final bytes = await VideoEditChannel.frameAt(_source!.file.path, at);
          if (mounted && bytes != null) {
            setState(() => _frame = bytes);
          }
        }
      } catch (_) {
        // A missing preview frame is not worth an error.
      } finally {
        _frameInFlight = false;
      }
    }());
  }

  Future<void> _togglePlay() async {
    final player = _player;
    if (player == null) {
      return;
    }
    if (_playing) {
      await player.pause();
      setState(() => _playing = false);
    } else {
      setState(() {
        _frame = null;
        _playing = true;
      });
      await player.seekTo(_range.start.round());
      await player.play();
    }
  }

  void _onTrim(RangeValues v) {
    if (v.end - v.start < 500) {
      return;
    }
    final movedStart = v.start != _range.start;
    setState(() {
      _range = v;
      _playing = false;
    });
    unawaited(_player?.pause());
    _requestFrame(movedStart ? v.start : v.end);
  }

  void _setAspect(_Aspect a) {
    final info = _info!;
    final ratio = switch (a) {
      _Aspect.original => 0.0,
      _Aspect.square => 1.0,
      _Aspect.fourThree => 4 / 3,
      _Aspect.sixteenNine => 16 / 9,
      _Aspect.nineSixteen => 9 / 16,
    };
    setState(() {
      _aspect = a;
      _crop = VideoEditLogic.centeredAspect(ratio, info.width, info.height);
    });
  }

  /// Exports; when a lossless trim is not possible for this file, asks before re-encoding (some quality loss).
  Future<ExportReport?> _exportWithConsent(VideoEditService service, EditVideoInfo info, EditPlan plan) async {
    Future<ExportReport> run({required bool allowReencode}) => service.export(
      _source!,
      info,
      plan,
      allowReencode: allowReencode,
      onStage: (s) {
        if (mounted) {
          setState(() {
            _stage = s;
            _exportProgress = 0;
          });
        }
      },
      onProgress: (p) => setState(() => _exportProgress = p),
    );
    try {
      return await run(allowReencode: false);
    } on NeedsReencode catch (e) {
      if (!mounted) {
        return null;
      }
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cannot trim without re-encoding'),
          content: Text(
            'This video cannot be trimmed as a lossless copy (${e.reason}). Re-encoding is slower and can reduce the '
            'quality a little. The result is never bigger than the original.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Re-encode')),
          ],
        ),
      );
      return yes == true ? run(allowReencode: true) : null;
    }
  }

  Future<void> _save() async {
    final info = _info!;
    final plan = _plan;
    if (plan.isNoop(info)) {
      ref.read(toastServiceProvider).error('Nothing to change yet');
      return;
    }
    final service = ref.read(videoEditServiceProvider);
    setState(() {
      _busy = true;
      _exportProgress = 0;
    });
    try {
      await _player?.pause();
      final report = await _exportWithConsent(service, info, plan);
      if (report == null) {
        return;
      }
      final file = report.file;
      final snappedStart = report.outcome.startMs;
      _processNote =
          'Video ${report.outcome.processLabel} in ${report.took.inSeconds}s.'
          '${snappedStart != null && snappedStart < plan.range.startMs ? ' It starts ${((plan.range.startMs - snappedStart) / 1000).toStringAsFixed(1)}s earlier than chosen, at the nearest keyframe.' : ''}';
      setState(() {
        _stage = 'Uploading';
        _exportProgress = 0;
      });
      final outcome = await service.save(widget.asset, file, _source!, keptMs: plan.keptMs,
        onUploadProgress: (p) => setState(() => _exportProgress = p),
      );
      await service.deleteOutput(file); // exported copies are never reused
      if (!mounted) {
        return;
      }
      await _afterSave(outcome);
    } catch (e) {
      if (mounted) {
        ref.read(toastServiceProvider).error('Could not save the video: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _afterSave(SaveOutcome outcome) async {
    final toast = ref.read(toastServiceProvider);
    final parts = <String>[
      if (outcome.savedToPhone) 'saved to the phone',
      if (outcome.uploaded) 'uploaded',
      if (outcome.excluded) 'excluded from backup, like the original',
    ];
    final summary = parts.isEmpty ? 'Edited copy created' : 'Edited copy ${parts.join(', ')}';
    final store = VideoEditPrefsStore(ref.read(driftProvider));
    var trash = await store.load();

    final choice = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Edited copy saved'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(summary),
              if (_processNote.isNotEmpty) Text(_processNote),
              if (outcome.warnings.isNotEmpty) ...[const SizedBox(height: 8), ...outcome.warnings.map((w) => Text('• $w'))],
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: trash,
                onChanged: (v) => setLocal(() => trash = v ?? false),
                title: const Text('Move the original to the trash'),
                subtitle: const Text('Not deleted: it can be restored from the trash.'),
              ),
            ],
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, trash), child: const Text('Done'))],
        ),
      ),
    );
    final wantTrash = choice ?? trash;
    await store.save(wantTrash);
    if (wantTrash) {
      try {
        await ref.read(videoEditServiceProvider).trashOriginal(widget.asset);
        toast.success('Original moved to the trash');
      } catch (e) {
        toast.error('Could not trash the original: $e');
      }
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit video'),
        actions: [if (info != null) TextButton(onPressed: _busy ? null : _save, child: const Text('Save'))],
      ),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
          : info == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(value: _loadProgress > 0 ? _loadProgress : null),
                  const SizedBox(height: 12),
                  Text(widget.asset.localId == null ? 'Downloading the video…' : 'Opening…'),
                ],
              ),
            )
          : Stack(
              children: [
                Column(
                  children: [
                    Expanded(child: _preview(info)),
                    _controls(info),
                  ],
                ),
                if (_busy) _busyOverlay(),
              ],
            ),
    );
  }

  Widget _busyOverlay() => Positioned.fill(
    child: ColoredBox(
      color: Colors.black54,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(value: _exportProgress > 0 ? _exportProgress : null),
            const SizedBox(height: 12),
            Text(
              _exportProgress > 0 ? '$_stage… ${(_exportProgress * 100).round()}%' : '$_stage…',
              style: const TextStyle(color: Colors.white),
            ),
            TextButton(onPressed: VideoEditChannel.cancel, child: const Text('Cancel')),
          ],
        ),
      ),
    ),
  );

  String _time(num ms) {
    final d = Duration(milliseconds: ms.round());
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final t = (d.inMilliseconds.remainder(1000) ~/ 100).toString();
    return d.inHours > 0 ? '${d.inHours}:${m.toString().padLeft(2, '0')}:$s.$t' : '$m:$s.$t';
  }

  /// The video with the crop frame on top, in the space the controls leave. The frame can be dragged by its edges and
  /// corners (or moved as a whole); [_edgeBuffer] around the picture lets it reach the very edge.
  Widget _preview(EditVideoInfo info) {
    final plan = _plan;
    final estimate = VideoEditLogic.estimateBytes(plan, info);
    return Padding(
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, box) {
          final avail = Size(box.maxWidth - 2 * _edgeBuffer, box.maxHeight - 2 * _edgeBuffer);
          final scale = math.min(avail.width / info.width, avail.height / info.height);
          final video = Size(info.width * scale, info.height * scale);
          final rect = Rect.fromLTWH((box.maxWidth - video.width) / 2, (box.maxHeight - video.height) / 2, video.width, video.height);
          return Stack(
            children: [
              Positioned.fromRect(
                rect: rect,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    NativeVideoPlayerView(onViewReady: _initPlayer),
                    if (_frame != null) Image.memory(_frame!, fit: BoxFit.fill, gaplessPlayback: true),
                  ],
                ),
              ),
              Positioned.fill(
                child: _CropFrame(
                  videoRect: rect,
                  crop: _crop,
                  onChanged: (c) => setState(() {
                    _crop = c;
                    _aspect = null;
                  }),
                ),
              ),
              Positioned(
                right: 8,
                bottom: 8,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(VideoEditLogic.formatBytes(info.sizeBytes), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4),
                          child: Icon(Icons.arrow_forward_rounded, size: 14, color: Colors.white70),
                        ),
                        Text(
                          '~${VideoEditLogic.formatBytes(estimate)}',
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Fixed at the bottom: trim slider, aspect presets and (for H.264 sources) the HEVC switch.
  Widget _controls(EditVideoInfo info) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RangeSlider(
              values: _range,
              max: info.durationMs.toDouble(),
              onChanged: _onTrim,
            ),
            Row(
              children: [
                Text(_time(_range.start), style: const TextStyle(fontSize: 12)),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      InkWell(
                        onTap: _togglePlay,
                        customBorder: const CircleBorder(),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 26),
                        ),
                      ),
                      Text('${_time(_range.end - _range.start)} kept', style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
                Text(_time(_range.end), style: const TextStyle(fontSize: 12)),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                for (final (a, label) in const [
                  (_Aspect.original, 'Original'),
                  (_Aspect.square, '1:1'),
                  (_Aspect.fourThree, '4:3'),
                  (_Aspect.sixteenNine, '16:9'),
                  (_Aspect.nineSixteen, '9:16'),
                ])
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: _AspectChip(label: label, selected: _aspect == a, onTap: () => _setAspect(a)),
                    ),
                  ),
              ],
            ),
            if (info.isH264)
              Row(
                children: [
                  const Expanded(child: Text('Convert to HEVC (about a third smaller)', style: TextStyle(fontSize: 12))),
                  Transform.scale(scale: 0.8, child: Switch(value: _toHevc, onChanged: (v) => setState(() => _toHevc = v))),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _AspectChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _AspectChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? scheme.primary : Colors.transparent,
          border: Border.all(color: selected ? scheme.primary : scheme.outline),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, color: selected ? scheme.onPrimary : scheme.onSurface)),
      ),
    );
  }
}

/// Draws the crop frame over the video and lets the user drag its edges, corners or the whole frame.
class _CropFrame extends StatefulWidget {
  final Rect videoRect;
  final CropRect crop;
  final ValueChanged<CropRect> onChanged;

  const _CropFrame({required this.videoRect, required this.crop, required this.onChanged});

  @override
  State<_CropFrame> createState() => _CropFrameState();
}

class _CropFrameState extends State<_CropFrame> {
  // Which sides the current drag moves; all four set means "move the whole frame".
  bool _l = false, _t = false, _r = false, _b = false;
  bool _active = false;

  Rect get _px {
    final v = widget.videoRect;
    final c = widget.crop;
    return Rect.fromLTRB(v.left + c.left * v.width, v.top + c.top * v.height, v.left + c.right * v.width, v.top + c.bottom * v.height);
  }

  void _start(Offset p) {
    final r = _px;
    final nearV = p.dy > r.top - _grab && p.dy < r.bottom + _grab;
    final nearH = p.dx > r.left - _grab && p.dx < r.right + _grab;
    _l = nearV && (p.dx - r.left).abs() < _grab;
    _r = nearV && (p.dx - r.right).abs() < _grab && !_l;
    _t = nearH && (p.dy - r.top).abs() < _grab;
    _b = nearH && (p.dy - r.bottom).abs() < _grab && !_t;
    _active = _l || _r || _t || _b;
    if (!_active && r.contains(p)) {
      _l = _t = _r = _b = true;
      _active = true;
    }
  }

  void _update(Offset delta) {
    if (!_active) {
      return;
    }
    final v = widget.videoRect;
    final c = widget.crop;
    final dx = delta.dx / v.width;
    final dy = delta.dy / v.height;
    const minSize = 0.08;
    var l = c.left, t = c.top, r = c.right, b = c.bottom;
    if (_l && _r && _t && _b) {
      final mx = dx.clamp(-l, 1 - r);
      final my = dy.clamp(-t, 1 - b);
      l += mx;
      r += mx;
      t += my;
      b += my;
    } else {
      if (_l) l = (l + dx).clamp(0.0, r - minSize);
      if (_r) r = (r + dx).clamp(l + minSize, 1.0);
      if (_t) t = (t + dy).clamp(0.0, b - minSize);
      if (_b) b = (b + dy).clamp(t + minSize, 1.0);
    }
    widget.onChanged(CropRect(l, t, r, b));
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (d) => _start(d.localPosition),
      onPanUpdate: (d) => _update(d.delta),
      onPanEnd: (_) => _active = false,
      child: CustomPaint(painter: _CropPainter(_px, widget.videoRect, widget.crop.isFull)),
    );
  }
}

class _CropPainter extends CustomPainter {
  final Rect frame;
  final Rect video;
  final bool full;

  const _CropPainter(this.frame, this.video, this.full);

  @override
  void paint(Canvas canvas, Size size) {
    if (!full) {
      final shade = Path()
        ..addRect(video)
        ..addRect(frame)
        ..fillType = PathFillType.evenOdd;
      canvas.drawPath(shade, Paint()..color = Colors.black54);
    }
    final line = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawRect(frame, line);
    final thin = Paint()
      ..color = Colors.white38
      ..strokeWidth = 0.8;
    for (var i = 1; i < 3; i++) {
      canvas.drawLine(Offset(frame.left + frame.width * i / 3, frame.top), Offset(frame.left + frame.width * i / 3, frame.bottom), thin);
      canvas.drawLine(Offset(frame.left, frame.top + frame.height * i / 3), Offset(frame.right, frame.top + frame.height * i / 3), thin);
    }
    final corner = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.square;
    const len = 18.0;
    for (final (x, y, sx, sy) in [
      (frame.left, frame.top, 1.0, 1.0),
      (frame.right, frame.top, -1.0, 1.0),
      (frame.left, frame.bottom, 1.0, -1.0),
      (frame.right, frame.bottom, -1.0, -1.0),
    ]) {
      canvas.drawLine(Offset(x, y), Offset(x + sx * len, y), corner);
      canvas.drawLine(Offset(x, y), Offset(x, y + sy * len), corner);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.frame != frame || old.video != video || old.full != full;
}
