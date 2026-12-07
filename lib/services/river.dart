import '../models.dart';

/// Pure selection and waterline logic for the river feed.
abstract final class River {
  static bool includes(
    Article article,
    Source? source, {
    required int nowMs,
    required Set<int> highlightedIds,
  }) =>
      article.read == 0 &&
      (article.scrollPosition > 0 ||
          (article.readLater == 0 &&
              article.favorite == 0 &&
              !highlightedIds.contains(article.id) &&
              (source == null ||
                  source.lifespanSecs == 0 ||
                  article.listedAt >= nowMs - source.lifespanSecs * 1000)));

  static List<Article> filter(
    List<Article> articles,
    Map<int, Source> sourcesById, {
    required int nowMs,
    required Set<int> highlightedIds,
  }) =>
      articles
          .where(
            (article) => includes(
              article,
              sourcesById[article.sourceId],
              nowMs: nowMs,
              highlightedIds: highlightedIds,
            ),
          )
          .toList();

  /// Returns the index of the first article at or below [anchorMs].
  ///
  /// The articles are expected to be ordered newest-first by [Article.listedAt].
  /// Returns zero if none are newer than the anchor, the list length if all are
  /// newer, and null if there is no anchor.
  static int? waterlineIndex(List<Article> articles, int? anchorMs) {
    if (anchorMs == null) return null;

    for (var index = 0; index < articles.length; index++) {
      if (articles[index].listedAt <= anchorMs) return index;
    }
    return articles.length;
  }

  static Set<int> newIds(List<Article> articles, int? anchorMs) {
    if (anchorMs == null) return {};

    return {
      for (final article in articles)
        if (article.listedAt > anchorMs)
          if (article.id != null) article.id!,
    };
  }
}
