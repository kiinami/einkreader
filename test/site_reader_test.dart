// The per-site reader contract: which hosts a reader owns, and how a page's
// relative/protocol-relative references become absolute URLs.
import 'package:einkreader/services/site_reader.dart';
import 'package:einkreader/services/site_readers.dart';
import 'package:einkreader/services/site_readers/xkcd.dart';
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

  const xkcdPage = '''
<html><body>
<div id="topContainer"><a href="/archive">Archive</a>
<a href="https://store.xkcd.com/"><img src="news.png" alt="Store news"></a></div>
<div id="middleContainer"><div id="ctitle">Dreams</div>
<ul class="comicNav"><li><a href="/136/">Prev</a></li></ul>
<div id="comic"><img src="//imgs.xkcd.com/comics/dreams.png"
title="In Connor&#39;s second thesis it is stated &#39;There is no fate but what we make for ourselves.&#39;"
alt="Dreams" /></div>
<div id="transcript" style="display: none">[[A is standing behind B]]</div></div>
<div id="bottom">Comics I enjoy:
<a href="http://threewordphrase.com/">Three Word Phrase</a></div>
</body></html>''';

  const xkcdCaption =
      "In Connor's second thesis it is stated 'There is no fate but what we "
      "make for ourselves.'";

  test('xkcd reads as the comic image with its title as an italic caption',
      () {
    const reader = XkcdReader();
    expect(reader.read(xkcdPage, 'https://xkcd.com/137/'),
        '![Dreams](https://imgs.xkcd.com/comics/dreams.png)\n\n*$xkcdCaption*');
  });

  test('xkcd falls back to alt text when the image has no title', () {
    const reader = XkcdReader();
    const page = '<div id="comic"><img src="https://imgs.xkcd.com/c/a.png" '
        'alt="A caption"></div>';
    expect(reader.read(page, 'https://xkcd.com/1/'),
        '![](https://imgs.xkcd.com/c/a.png)\n\n*A caption*');
  });

  test('a caption with markdown delimiters stays plain text', () {
    const reader = XkcdReader();
    const page = '<div id="comic"><img src="https://imgs.xkcd.com/c/a.png" '
        'title="a*b_c"></div>';
    final markdown = reader.read(page, 'https://xkcd.com/1/')!;
    expect(markdown, '![](https://imgs.xkcd.com/c/a.png)\n\na*b_c');
    expect(markdown, isNot(contains('*a*b_c*')),
        reason: 'italics holding a delimiter would close the span early');
  });

  test('the image alt is dropped when it repeats the caption', () {
    const reader = XkcdReader();
    const page = '<div id="comic"><img src="https://imgs.xkcd.com/c/a.png" '
        'title="Same text" alt="Same text"></div>';
    expect(reader.read(page, 'https://xkcd.com/1/'),
        '![](https://imgs.xkcd.com/c/a.png)\n\n*Same text*');
  });

  test('xkcd returns null without a comic image or a usable src', () {
    const reader = XkcdReader();
    expect(reader.read('<main><p>store news</p></main>', 'https://xkcd.com/'),
        isNull);
    expect(
        reader.read('<div id="comic"><img alt="x"></div>', 'https://xkcd.com/'),
        isNull);
  });

  test('the registry finds the xkcd reader and nothing else', () {
    expect(siteReaderFor('https://xkcd.com/137/'), isA<XkcdReader>());
    expect(siteReaderFor('https://www.xkcd.com/137/'), isA<XkcdReader>());
    expect(siteReaderFor('https://store.xkcd.com/'), isA<XkcdReader>(),
        reason: 'host suffix matches; its read() returns null for a store page');
    expect(siteReaderFor('https://example.com/post'), isNull);
    expect(siteReaderFor(null), isNull);
  });
}
