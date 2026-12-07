import 'package:einkreader/models.dart';
import 'package:einkreader/services/river.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const nowMs = 1000000;

  Article article(
    int id, {
    int sourceId = 1,
    int listedAt = nowMs - 60000,
    int read = 0,
    int readLater = 0,
    int favorite = 0,
    double scrollPosition = 0,
  }) => Article(
    id: id,
    sourceId: sourceId,
    guid: 'article-$id',
    title: 'Article $id',
    createdAt: listedAt,
    publishedAt: listedAt,
    read: read,
    readLater: readLater,
    favorite: favorite,
    scrollPosition: scrollPosition,
  );

  const source = Source(
    type: SourceType.rss,
    title: 'Source',
    url: 'https://example.com/feed',
    createdAt: 0,
    lifespanSecs: 3600,
  );

  test('read, saved, favorite and highlighted articles leave the river', () {
    final plain = article(1);
    final read = article(2, read: 1);
    final saved = article(3, readLater: 1);
    final favorite = article(4, favorite: 1);
    final highlighted = article(5);

    expect(
      River.includes(plain, source, nowMs: nowMs, highlightedIds: {}),
      isTrue,
    );
    expect(
      River.includes(read, source, nowMs: nowMs, highlightedIds: {}),
      isFalse,
    );
    expect(
      River.includes(saved, source, nowMs: nowMs, highlightedIds: {}),
      isFalse,
    );
    expect(
      River.includes(favorite, source, nowMs: nowMs, highlightedIds: {}),
      isFalse,
    );
    expect(
      River.includes(
        highlighted,
        source,
        nowMs: nowMs,
        highlightedIds: {highlighted.id!},
      ),
      isFalse,
    );
  });

  test('a half-read article stays, even saved and past its lifespan', () {
    final halfRead = article(
      1,
      listedAt: nowMs - 2 * 60 * 60 * 1000,
      readLater: 1,
      favorite: 1,
      scrollPosition: 100,
    );
    final untouched = article(2, listedAt: nowMs - 2 * 60 * 60 * 1000);

    expect(
      River.includes(
        halfRead,
        source,
        nowMs: nowMs,
        highlightedIds: {halfRead.id!},
      ),
      isTrue,
    );
    expect(
      River.includes(untouched, source, nowMs: nowMs, highlightedIds: {}),
      isFalse,
    );
  });

  test('lifespan filters by listedAt; 0 means forever', () {
    final old = article(1, listedAt: nowMs - 2 * 60 * 60 * 1000);
    final atLifespanBoundary = article(2, listedAt: nowMs - 3600 * 1000);
    const forever = Source(
      type: SourceType.rss,
      title: 'Forever',
      url: 'https://example.com/forever',
      createdAt: 0,
      lifespanSecs: 0,
    );

    expect(
      River.includes(old, source, nowMs: nowMs, highlightedIds: {}),
      isFalse,
    );
    expect(
      River.includes(old, forever, nowMs: nowMs, highlightedIds: {}),
      isTrue,
    );
    expect(
      River.includes(
        atLifespanBoundary,
        source,
        nowMs: nowMs,
        highlightedIds: {},
      ),
      isTrue,
    );
  });

  test('filter preserves order and keeps articles with no matching source', () {
    final newest = article(1, listedAt: 300, sourceId: 1);
    final missingSource = article(2, listedAt: 200, sourceId: 2);
    final expired = article(
      3,
      listedAt: nowMs - 2 * 60 * 60 * 1000,
      sourceId: 1,
    );

    expect(
      River.filter(
        [newest, missingSource, expired],
        {1: source},
        nowMs: nowMs,
        highlightedIds: {},
      ),
      [newest, missingSource],
    );
  });

  test('waterlineIndex splits new from old and caps at both ends', () {
    final list = [
      article(1, listedAt: 300),
      article(2, listedAt: 200),
      article(3, listedAt: 150),
      article(4, listedAt: 100),
    ];

    expect(River.waterlineIndex(list, 150), 2);
    expect(River.waterlineIndex(list, 350), 0);
    expect(River.waterlineIndex(list, 50), 4);
    expect(River.waterlineIndex(list, null), isNull);
  });

  test('newIds is empty without an anchor and keeps ids above it', () {
    final list = [
      article(1, listedAt: 300),
      article(2, listedAt: 200),
      article(3, listedAt: 150),
      article(4, listedAt: 100),
    ];

    expect(River.newIds(list, 150), {list[0].id!, list[1].id!});
    expect(River.newIds(list, null), isEmpty);
  });
}
