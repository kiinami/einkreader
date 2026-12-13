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
