import 'package:html/parser.dart' as html_parser;

import '../site_reader.dart';

/// xkcd is a comic page, not prose: read the comic and give its hover text —
/// the joke html2md would drop — its own paragraph.
class XkcdReader extends SiteReader {
  const XkcdReader();

  @override
  List<String> get hosts => const ['xkcd.com'];

  @override
  String? read(String html, String url) {
    final img = html_parser.parse(html).querySelector('#comic img');
    if (img == null) return null;
    final src = resolveRef(url, img.attributes['src']);
    if (src == null) return null;
    final alt = _oneLine(img.attributes['alt']);
    final caption = _oneLine(img.attributes['title']) ?? alt;
    // The alt is only a placeholder for a missing picture: drop it when it is
    // the caption itself (current xkcd ships the hover text in both) or when
    // brackets would break the image syntax — the renderer's inline patterns
    // do not honour escapes inside their delimiters.
    final altText =
        alt != null && alt != caption && !_breaksImage(alt) ? alt : '';
    final image = '![$altText]($src)';
    if (caption == null) return image;
    // Italics only when the caption cannot be read as markup: the renderer's
    // emphasis pattern ends at the next delimiter, so a '*' in the text would
    // close the span early and leak markup into the comic's line.
    return '$image\n\n${_isPlain(caption) ? '*$caption*' : caption}';
  }

  static bool _breaksImage(String alt) => RegExp(r'[\[\]]').hasMatch(alt);

  static bool _isPlain(String caption) => !RegExp(r'[*_`]').hasMatch(caption);

  static String? _oneLine(String? raw) {
    final text = (raw ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.isEmpty ? null : text;
  }
}
