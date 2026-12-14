import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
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

enum _Aspect { original, square, fourThree, sixteenNine, nineSixteen, free }

class _VideoEditorPageState extends ConsumerState<VideoEditorPage> {
  EditSource? _source;
  EditVideoInfo? _info;
  String? _error;
  double _loadProgress = 0;

  NativeVideoPlayerController? _player;
  RangeValues _range = const RangeValues(0, 1);
  CropRect _crop = CropRect.full;
  _Aspect _aspect = _Aspect.original;
  bool _toHevc = false;

  bool _busy = false;
  double _exportProgress = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(VideoEditChannel.cancel());
    unawaited(ref.read(videoEditServiceProvider).clearWorkDir());
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final service = ref.read(videoEditServiceProvider);
      final source = await service.prepare(widget.asset, onProgress: (p) => setState(() => _loadProgress = p));
      final info = await VideoEditChannel.probe(source.file.path);
      if (info.durationMs <= 0 || info.width <= 0) throw 'This video cannot be edited';
      if (!mounted) return;
      setState(() {
        _source = source;
        _info = info;
        _range = RangeValues(0, info.durationMs.toDouble());
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _initPlayer(NativeVideoPlayerController c) async {
    _player = c;
    final file = _source!.file;
    final source = await VideoSource.init(path: file.uri.toString(), type: VideoSourceType.file);
    await c.loadVideoSource(source);
    await c.setVolume(0);
  }

  EditPlan get _plan => EditPlan(
    segments: [TrimSegment(_range.start.round(), _range.end.round())],
    crop: _crop.isFull ? CropRect.full : _crop.snapped(_info!.width, _info!.height),
    toHevc: _toHevc,
  );

  void _setAspect(_Aspect a) {
    final info = _info!;
    final ratio = switch (a) {
      _Aspect.original => 0.0,
      _Aspect.square => 1.0,
      _Aspect.fourThree => 4 / 3,
      _Aspect.sixteenNine => 16 / 9,
      _Aspect.nineSixteen => 9 / 16,
      _Aspect.free => -1.0,
    };
    setState(() {
      _aspect = a;
      if (a == _Aspect.free) {
        _crop = _crop.isFull ? const CropRect(0.1, 0.1, 0.9, 0.9) : _crop;
      } else {
        _crop = VideoEditLogic.centeredAspect(ratio, info.width, info.height);
      }
    });
  }

  void _moveCrop(Offset deltaFraction) {
    final dx = deltaFraction.dx.clamp(-_crop.left, 1 - _crop.right);
    final dy = deltaFraction.dy.clamp(-_crop.top, 1 - _crop.bottom);
    setState(() => _crop = CropRect(_crop.left + dx, _crop.top + dy, _crop.right + dx, _crop.bottom + dy));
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
      final file = await service.export(_source!, info, plan, onProgress: (p) => setState(() => _exportProgress = p));
      final outcome = await service.save(widget.asset, file, _source!, keptMs: plan.keptMs);
      if (!mounted) return;
      await _afterSave(outcome);
    } catch (e) {
      if (mounted) ref.read(toastServiceProvider).error('Could not save the video: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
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
        actions: [
          if (info != null) TextButton(onPressed: _busy ? null : _save, child: const Text('Save')),
        ],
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
          : Stack(children: [_editor(info), if (_busy) _busyOverlay()]),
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
            Text('Saving… ${(_exportProgress * 100).round()}%', style: const TextStyle(color: Colors.white)),
            TextButton(onPressed: VideoEditChannel.cancel, child: const Text('Cancel')),
          ],
        ),
      ),
    ),
  );

  String _time(num ms) {
    final d = Duration(milliseconds: ms.round());
    final m = d.inMinutes.remainder(60).toString().padLeft(1, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final t = ((d.inMilliseconds.remainder(1000)) ~/ 100).toString();
    return d.inHours > 0 ? '${d.inHours}:${m.padLeft(2, '0')}:$s.$t' : '$m:$s.$t';
  }

  Widget _editor(EditVideoInfo info) {
    final plan = _plan;
    final estimate = VideoEditLogic.estimateBytes(plan, info);
    final trimOnly = plan.isTrimOnly();
    return ListView(
      children: [
        AspectRatio(
          aspectRatio: info.width / info.height,
          child: LayoutBuilder(
            builder: (context, box) => Stack(
              children: [
                NativeVideoPlayerView(onViewReady: _initPlayer),
                Positioned.fill(
                  child: GestureDetector(
                    onPanUpdate: _crop.isFull
                        ? null
                        : (d) => _moveCrop(Offset(d.delta.dx / box.maxWidth, d.delta.dy / box.maxHeight)),
                    child: CustomPaint(painter: _CropPainter(_crop)),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Trim', style: TextStyle(fontWeight: FontWeight.bold)),
              RangeSlider(
                values: _range,
                min: 0,
                max: info.durationMs.toDouble(),
                onChanged: (v) {
                  final movedStart = v.start != _range.start;
                  setState(() => _range = v);
                  unawaited(_player?.seekTo((movedStart ? v.start : v.end).round()));
                },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Text(_time(_range.start)), Text('${_time(_range.end - _range.start)} kept'), Text(_time(_range.end))],
              ),
              const SizedBox(height: 16),
              const Text('Crop', style: TextStyle(fontWeight: FontWeight.bold)),
              Wrap(
                spacing: 8,
                children: [
                  for (final (a, label) in const [
                    (_Aspect.original, 'Original'),
                    (_Aspect.square, '1:1'),
                    (_Aspect.fourThree, '4:3'),
                    (_Aspect.sixteenNine, '16:9'),
                    (_Aspect.nineSixteen, '9:16'),
                    (_Aspect.free, 'Free'),
                  ])
                    ChoiceChip(label: Text(label), selected: _aspect == a, onSelected: (_) => _setAspect(a)),
                ],
              ),
              if (_aspect == _Aspect.free) ...[
                RangeSlider(
                  values: RangeValues(_crop.left, _crop.right),
                  onChanged: (v) => setState(() => _crop = CropRect(v.start, _crop.top, v.end, _crop.bottom)),
                ),
                RangeSlider(
                  values: RangeValues(_crop.top, _crop.bottom),
                  onChanged: (v) => setState(() => _crop = CropRect(_crop.left, v.start, _crop.right, v.end)),
                ),
              ] else if (!_crop.isFull)
                const Padding(padding: EdgeInsets.only(top: 4), child: Text('Drag the video to move the crop.')),
              if (info.isH264)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _toHevc,
                  onChanged: (v) => setState(() => _toHevc = v),
                  title: const Text('Convert to HEVC'),
                  subtitle: const Text('About a third smaller. Needs a re-encode and may not play on very old devices.'),
                ),
              const SizedBox(height: 12),
              Text(
                trimOnly
                    ? 'Trim only: the video is copied without re-encoding, so there is no quality loss.'
                    : 'The cropped video is re-encoded in ${_toHevc ? 'HEVC' : 'its original codec'} at the same quality per pixel.',
              ),
              const SizedBox(height: 4),
              Text(
                'Original ${VideoEditLogic.formatBytes(info.sizeBytes)} → about ${VideoEditLogic.formatBytes(estimate)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (info.isHdr) const Text('HDR is kept.'),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ],
    );
  }
}

class _CropPainter extends CustomPainter {
  final CropRect crop;

  const _CropPainter(this.crop);

  @override
  void paint(Canvas canvas, Size size) {
    if (crop.isFull) return;
    final rect = Rect.fromLTRB(crop.left * size.width, crop.top * size.height, crop.right * size.width, crop.bottom * size.height);
    final shade = Path()
      ..addRect(Offset.zero & size)
      ..addRect(rect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(shade, Paint()..color = Colors.black54);
    canvas.drawRect(
      rect,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.crop != crop;
}
