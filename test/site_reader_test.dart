// The per-site reader contract: which hosts a reader owns, and how a page's
// relative/protocol-relative references become absolute URLs.
import 'package:einkreader/services/site_reader.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeReader extends SiteReader {
  const _FakeReader();
  @override
  List<String> get hosts => const ['xkcd.com'];
  @override
  String? read(String html, String url) => null;
}

void main() {
  const reader = _FakeReader();

  test('host matching covers bare host, www and case, not lookalikes', () {
    expect(reader.matchesHost('https://xkcd.com/137/'), isTrue);
    expect(reader.matchesHost('https://www.xkcd.com/137/'), isTrue);
    expect(reader.matchesHost('https://XKCD.com/137/'), isTrue);
    expect(reader.matchesHost('https://xkcd.com:443/137/'), isTrue);
    expect(reader.matchesHost('https://store.xkcd.com/'), isTrue,
        reason: 'subdomains match; the reader itself decides whether it '
            'recognises the page');
    expect(reader.matchesHost('https://notxkcd.com/'), isFalse);
    expect(reader.matchesHost('https://xkcd.com.example.com/'), isFalse);
    expect(reader.matchesHost(null), isFalse);
    expect(reader.matchesHost('not a url'), isFalse);
  });

  test('resolveRef absolute-resolves protocol-relative and relative refs', () {
    expect(resolveRef('https://xkcd.com/137/', '//imgs.xkcd.com/comics/a.png'),
        'https://imgs.xkcd.com/comics/a.png');
    expect(resolveRef('https://xkcd.com/137/', '/comics/a.png'),
        'https://xkcd.com/comics/a.png');
    expect(resolveRef('https://xkcd.com/137/', 'https://cdn.example/a.png'),
        'https://cdn.example/a.png');
    expect(resolveRef('https://xkcd.com/137/', null), isNull);
    expect(resolveRef('https://xkcd.com/137/', ''), isNull);
    expect(resolveRef('https://xkcd.com/137/', 'data:image/png;base64,AA'),
        isNull);
  });
}
