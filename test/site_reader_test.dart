// The per-site reader contract: which hosts a reader owns, and how a page's
// relative/protocol-relative references become absolute URLs.
import 'package:einkreader/services/site_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart' as dom;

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

  const page = '''
<html><body><nav>Site nav</nav>
<article class="post"><h1>The title</h1>
<p>Body text that is comfortably long enough to convert.</p>
<div class="share">Share this</div>
<img src="/pic.png" alt="Pic"></article></body></html>''';

  test('SelectorReader keeps the content element, drops chrome, resolves URLs',
      () {
    const reader = SelectorReader(
        hosts: ['example.com'], content: 'article.post', drop: ['.share']);
    final markdown = reader.read(page, 'https://example.com/post')!;
    expect(markdown, contains('The title'));
    expect(markdown, contains('Body text that is comfortably long enough'));
    expect(markdown, contains('](https://example.com/pic.png)'));
    expect(markdown, isNot(contains('Share this')));
    expect(markdown, isNot(contains('Site nav')));
  });

  test('SelectorReader returns null when its selector misses', () {
    const reader =
        SelectorReader(hosts: ['example.com'], content: 'main.article');
    expect(reader.read(page, 'https://example.com/post'), isNull);
  });

  test('SelectorReader lets a site override the conversion', () {
    final reader = SelectorReader(
        hosts: ['example.com'],
        content: 'article.post',
        transform: (dom.Element content, String url) => 'custom: $url');
    expect(reader.read(page, 'https://example.com/post'),
        'custom: https://example.com/post');
  });
}
