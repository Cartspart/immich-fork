/// Removes anything that could identify a person, a server or a photo from text that goes into the diagnostic log.
///
/// The log is meant to be sent to someone else, so it only ever holds counts, state names and error *kinds*. Free text
/// (exception messages) is still scrubbed here as a second line of defence, because messages from the platform or from
/// libraries can contain addresses, file paths and ids.
library;

final _url = RegExp(r'[a-zA-Z][a-zA-Z0-9+.\-]*://\S+');
final _email = RegExp(r'[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+');
final _uuid = RegExp(r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}');
final _ip = RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b');
// Tailscale device names ("box.tail1234.ts.net") and Tailscale's IPv6 addresses (fd7a:115c:a1e0:...).
final _tailnetName = RegExp(r'\b[a-z0-9_-]+(?:\.[a-z0-9_-]+)*\.ts\.net\b', caseSensitive: false);
final _tailnetIp6 = RegExp(r'\bfd7a:[0-9a-f:]+', caseSensitive: false);
// Absolute file paths ("/storage/emulated/0/DCIM/x.jpg"). The lookbehind keeps "package:a/b.dart" intact.
final _path = RegExp(r'(?<![\w/:.])/(?:[^\s/:\x27"]+/)+[^\s:\x27"]*');
// Long opaque strings: tokens, hashes, base64 checksums.
final _token = RegExp(r'\b[A-Za-z0-9+/_\-]{24,}={0,2}');

/// Scrubs a free-text message: single line, no urls, emails, ids, addresses, paths or tokens, at most [maxLength] chars.
String scrubMessage(String input, {int maxLength = 200}) {
  var s = input
      .replaceAll(_url, '<url>')
      .replaceAll(_email, '<email>')
      .replaceAll(_tailnetName, '<tailnet-name>')
      .replaceAll(_tailnetIp6, '<ip>')
      .replaceAll(_uuid, '<id>')
      .replaceAll(_ip, '<ip>')
      .replaceAll(_path, '<path>')
      .replaceAll(_token, '<token>')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (s.length > maxLength) {
    s = '${s.substring(0, maxLength)}...';
  }
  return s;
}

/// Scrubs a stack trace: keeps the code locations (they say where the app failed) but not urls with file paths, emails
/// or ids. At most [maxLines] lines.
String scrubStack(StackTrace? stack, {int maxLines = 25}) {
  if (stack == null) {
    return '';
  }
  final lines = stack.toString().split('\n').where((l) => l.trim().isNotEmpty).take(maxLines);
  return lines
      .map(
        (l) => l
            .replaceAll(RegExp(r'file://\S+'), '<file>')
            .replaceAll(_email, '<email>')
            .replaceAll(_tailnetName, '<tailnet-name>')
            .replaceAll(_uuid, '<id>')
            .replaceAll(_ip, '<ip>'),
      )
      .join('\n');
}
