import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/copy_image/copy_image_service.dart';
import 'package:immich_mobile/utils/action_button.utils.dart';

void main() {
  test('only formats other apps can paste are used as they are', () {
    for (final path in ['/a/b.jpg', '/a/b.JPEG', '/a/b.png', '/a/b.webp', '/a/b.gif']) {
      expect(CopyImageService.isPasteableExtension(path), isTrue, reason: path);
    }
    for (final path in ['/a/b.heic', '/a/b.dng', '/a/b', '/a/b.mp4']) {
      expect(CopyImageService.isPasteableExtension(path), isFalse, reason: path);
    }
  });

  test('downloaded previews get an extension from their content type, defaulting to jpg', () {
    expect(CopyImageService.extensionForContentType('image/webp'), '.webp');
    expect(CopyImageService.extensionForContentType('image/png; charset=binary'), '.png');
    expect(CopyImageService.extensionForContentType('image/jpeg'), '.jpg');
    expect(CopyImageService.extensionForContentType(null), '.jpg');
    expect(CopyImageService.extensionForContentType('application/octet-stream'), '.jpg');
  });

  test('the viewer menu lists "copy image" directly above "download"', () {
    final order = ActionButtonBuilder.defaultViewerKebabMenuOrder;
    expect(order.indexOf(ActionButtonType.copyToClipboard) + 1, order.indexOf(ActionButtonType.download));
  });
}
