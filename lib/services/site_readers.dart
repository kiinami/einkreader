import 'site_reader.dart';
import 'site_readers/xkcd.dart';

/// Every site we read ourselves. Ordered: the first reader whose host matches
/// is used; add a site by adding it here.
const List<SiteReader> siteReaders = [XkcdReader()];

/// The reader for [url], or null when the generic extractor should handle it.
SiteReader? siteReaderFor(String? url) {
  for (final reader in siteReaders) {
    if (reader.matchesHost(url)) return reader;
  }
  return null;
}
