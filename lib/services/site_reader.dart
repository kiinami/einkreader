import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'extractor.dart';

/// A reader for one site's article shape, run instead of the generic
/// [ArticleExtractor] heuristic when its host matches.
abstract class SiteReader {
  const SiteReader();

  /// Host suffixes this reader owns, e.g. `['xkcd.com']`. Matched against the
  /// URL host, its `www.`/subdomain forms included.
  List<String> get hosts;

  /// Article Markdown, or null when this page is not what the reader expects
  /// and the generic extractor should try instead.
  String? read(String html, String url);

  bool matchesHost(String? url) {
    final host = url == null ? null : Uri.tryParse(url)?.host.toLowerCase();
    if (host == null || host.isEmpty) return false;
    for (final candidate in hosts) {
      final owned = candidate.toLowerCase();
      if (host == owned || host.endsWith('.$owned')) return true;
    }
    return false;
  }
}

/// [ref] resolved against [pageUrl]: covers absolute, `/absolute-path` and
/// protocol-relative `//host/path` references. Null for refs that must stay
/// on the page (`data:` payloads) or are missing.
String? resolveRef(String pageUrl, String? ref) {
  if (ref == null || ref.trim().isEmpty) return null;
  if (ref.startsWith('data:')) return null;
  final base = Uri.tryParse(pageUrl);
  if (base == null || !base.hasScheme) return null;
  return base.resolve(ref.trim()).toString();
}

/// The common shape of a site reader: take one element as the article,
/// discard the page's chrome inside it, absolutise its links, convert it to
/// Markdown.
class SelectorReader extends SiteReader {
  const SelectorReader({
    required this.hosts,
    required this.content,
    this.drop = const [],
    this.transform,
  });

  @override
  final List<String> hosts;

  /// CSS selector for the element holding the article.
  final String content;

  /// Selectors removed inside [content] before conversion.
  final List<String> drop;

  /// Replaces the HTML→Markdown conversion when a site needs more than a
  /// selector; the Markdown it returns is used as-is.
  final String? Function(dom.Element content, String url)? transform;

  @override
  String? read(String html, String url) {
    final root = html_parser.parse(html).querySelector(content);
    if (root == null) return null;
    for (final selector in drop) {
      for (final el in root.querySelectorAll(selector)) {
        el.remove();
      }
    }
    for (final (tag, attribute) in const [('img', 'src'), ('a', 'href')]) {
      for (final el in root.querySelectorAll(tag)) {
        final resolved = resolveRef(url, el.attributes[attribute]);
        if (resolved != null) el.attributes[attribute] = resolved;
      }
    }
    final markdown = transform?.call(root, url) ??
        ArticleExtractor.convertHtmlToMarkdown(root.outerHtml);
    return markdown.trim().isEmpty ? null : markdown;
  }
}
