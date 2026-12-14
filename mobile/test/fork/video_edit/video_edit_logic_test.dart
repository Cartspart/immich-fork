import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/video_edit/logic/video_edit_logic.dart';
import 'package:immich_mobile/fork/video_edit/model/video_edit_models.dart';

void main() {
  const info = EditVideoInfo(
    width: 1920,
    height: 1080,
    durationMs: 60000,
    bitrate: 20000000,
    sizeBytes: 150000000,
    mime: 'video/avc',
  );
  EditPlan plan({int start = 0, int end = 60000, CropRect crop = CropRect.full, bool hevc = false}) =>
      EditPlan(segments: [TrimSegment(start, end)], crop: crop, toHevc: hevc);

  test('trim only copies the video: size follows the kept time, no bitrate', () {
    final p = plan(start: 10000, end: 40000);
    expect(p.isTrimOnly(), isTrue);
    expect(VideoEditLogic.targetBitrate(p, info), isNull);
    expect(VideoEditLogic.estimateBytes(p, info), 75000000);
  });

  test('a crop gets a bitrate proportional to the kept area and never grows the file', () {
    final p = plan(crop: const CropRect(0, 0, 0.5, 1));
    final rate = VideoEditLogic.targetBitrate(p, info)!;
    expect(rate, lessThan(info.bitrate ~/ 2));
    expect(VideoEditLogic.estimateBytes(p, info), lessThanOrEqualTo(info.sizeBytes));
  });

  test('HEVC lowers the bitrate only for H.264 sources', () {
    final h264 = VideoEditLogic.targetBitrate(plan(crop: const CropRect(0, 0, 1, 0.5), hevc: true), info)!;
    final same = VideoEditLogic.targetBitrate(plan(crop: const CropRect(0, 0, 1, 0.5)), info)!;
    expect(h264, lessThan(same));
    const hevcInfo = EditVideoInfo(width: 1920, height: 1080, durationMs: 60000, bitrate: 20000000, sizeBytes: 150000000, mime: 'video/hevc');
    final unchanged = VideoEditLogic.targetBitrate(plan(crop: const CropRect(0, 0, 1, 0.5), hevc: true), hevcInfo)!;
    expect(unchanged, same);
  });

  test('retry always lowers the bitrate and respects the floor', () {
    final next = VideoEditLogic.retryBitrate(usedBitrate: 10000000, actualBytes: 20000000, budget: 10000000);
    expect(next, lessThan(10000000));
    expect(VideoEditLogic.retryBitrate(usedBitrate: 160000, actualBytes: 0, budget: 1), VideoEditLogic.minBitrate);
  });

  test('centered aspect crops stay inside the frame', () {
    final sq = VideoEditLogic.centeredAspect(1, 1920, 1080);
    expect(sq.top, 0);
    expect(sq.bottom, 1);
    expect(sq.width * 1920, closeTo(1080, 1));
    final tall = VideoEditLogic.centeredAspect(9 / 16, 1920, 1080);
    expect(tall.width * 1920 / (tall.height * 1080), closeTo(9 / 16, 0.01));
    expect(VideoEditLogic.centeredAspect(16 / 9, 1920, 1080).isFull, isTrue);
  });

  test('snapped crops land on even pixels', () {
    final c = const CropRect(0.1234, 0.2345, 0.8, 0.9).snapped(1920, 1080);
    for (final v in [c.left * 1920, c.right * 1920, c.top * 1080, c.bottom * 1080]) {
      expect(v.round() % 2, 0);
    }
  });

  test('no-op plans are detected', () {
    expect(plan().isNoop(info), isTrue);
    expect(plan(end: 59000).isNoop(info), isFalse);
  });

  test('a crop dragged back to almost full counts as no crop', () {
    expect(const CropRect(0.004, 0.0, 0.995, 1).isFull, isTrue);
    expect(const CropRect(0.05, 0, 1, 1).isFull, isFalse);
  });

  test('edited names do not stack', () {
    expect(VideoEditLogic.editedName('IMG_1.mov'), 'IMG_1_edited.mp4');
    expect(VideoEditLogic.editedName('IMG_1_edited.mp4'), 'IMG_1_edited.mp4');
  });
}
