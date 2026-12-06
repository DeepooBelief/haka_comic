import 'dart:async';

import 'package:haka_comic/config/app_config.dart';
import 'package:haka_comic/database/history_helper.dart';
import 'package:haka_comic/database/local_favorites_helper.dart';
import 'package:haka_comic/database/read_record_helper.dart';
import 'package:haka_comic/network/http.dart';
import 'package:haka_comic/network/models.dart';
import 'package:haka_comic/utils/log.dart';
import 'package:haka_comic/views/recommendation/recommendation_feedback.dart';
import 'package:haka_comic/views/recommendation/recommendation_ranker.dart';

typedef _CatalogQuery = ({
  String? tag,
  String? category,
  String? author,
  ComicSortType sort,
});
typedef _Source = ({_CatalogQuery query, bool discovery});

class RecommendationEngine {
  static const _batchSize = 24;

  final _cursors = <_CatalogQuery, _CatalogCursor>{};
  final _pending = <String, RecommendationCandidate>{};
  final _shown = <String>{};
  List<Doc> _recent = [];

  Future<({List<Doc> comics, bool hasMore})> nextBatch({
    required bool Function(Doc) allowsComic,
    required List<RecommendationFeedback> feedback,
  }) async {
    final config = AppConf();
    final (history, progress, favorites, likes) = await (
      HistoryHelper().queryAllForScoring(),
      ReadRecordHelper().queryAllPageNos(),
      _loadFavorites(),
      HistoryHelper().queryRecommendationLikes(config.email),
    ).wait;
    final dismissed = feedback.map((item) => item.id).toSet();
    bool allowsPreference(Doc comic) =>
        !dismissed.contains(comic.uid) && allowsComic(comic);
    final discoveryRatio = config.recSerendipity.clamp(0.0, 0.4);
    final ranker = RecommendationRanker(
      history: history.where(allowsPreference).toList(),
      progress: progress,
      favorites: favorites.where(allowsPreference).toList(),
      likes: likes.where(allowsPreference),
      now: DateTime.now(),
      halfLifeDays: config.recHalfLife,
      authorWeight: config.recAuthorWeight,
      feedback: feedback,
    );
    final excluded = {
      ...history.map((comic) => comic.uid),
      ...progress.keys,
      ...favorites.map((comic) => comic.uid),
      ...likes.map((comic) => comic.uid),
      ...dismissed,
    };
    bool eligible(Doc comic) =>
        !excluded.contains(comic.uid) &&
        !_shown.contains(comic.uid) &&
        allowsComic(comic);
    _pending.removeWhere((_, item) => !eligible(item.comic));

    final tags = ranker.tags;
    final categories = ranker.categories;
    final authors = ranker.authors;
    final personalized =
        tags.isNotEmpty || categories.isNotEmpty || authors.isNotEmpty;
    final sources = <_Source>[
      for (final tag in tags.take(3)) _source(tag: tag),
      for (final category in categories.take(2)) _source(category: category),
      for (final author in authors.take(1)) _source(author: author),
      if (personalized && discoveryRatio > 0) ...[
        for (final tag in tags.skip(3).take(1))
          _source(tag: tag, discovery: true),
        for (final category in categories.skip(2).take(1))
          _source(category: category, discovery: true),
        _source(discovery: true),
        _source(sort: ComicSortType.ld, discovery: true),
      ],
    ];
    final catalog = [
      _source(),
      _source(sort: ComicSortType.ld, discovery: true),
    ];

    _CatalogCursor cursor(_Source source) =>
        _cursors.putIfAbsent(source.query, _CatalogCursor.new);

    List<_Source> availableSources([Set<_CatalogQuery> skip = const {}]) {
      bool openSource(_Source source) =>
          !skip.contains(source.query) && !cursor(source).exhausted;
      final open = sources.where(openSource).toList();
      if (open.isNotEmpty) return open;
      return catalog.where(openSource).toList();
    }

    final failures = <_CatalogQuery>{};
    Object? firstError;
    StackTrace? firstStack;
    for (var round = 0; round < 2; round++) {
      var available = availableSources(failures);
      if (_pending.length >= _batchSize) {
        if (round > 0 || _pending.length >= 2 * _batchSize) break;
        // A new taste signal can bring in fresh candidates
        // before the current buffer is exhausted.
        available = available
            .where((source) {
              final query = source.query;
              return cursor(source).page == 1 &&
                  (query.tag != null ||
                      query.category != null ||
                      query.author != null);
            })
            .take(2)
            .toList();
      }
      if (available.isEmpty) break;
      available.sort((a, b) => cursor(a).page.compareTo(cursor(b).page));
      final discovery = available
          .where((source) => source.discovery)
          .firstOrNull;
      final wave = [
        ...available
            .where((source) => source != discovery)
            .take(discovery == null ? 4 : 3),
        ?discovery,
      ];
      await Future.wait([
        for (final source in wave)
          () async {
            final query = source.query;
            final position = cursor(source);
            try {
              final response = await fetchComics(
                ComicsPayload(
                  page: position.page,
                  t: query.tag,
                  c: query.category,
                  a: query.author,
                  s: query.sort,
                ),
              );
              final page = response.comics;
              for (final comic in page.docs.where(eligible)) {
                final previous = _pending[comic.uid];
                if (previous == null ||
                    (previous.discovery && !source.discovery)) {
                  _pending[comic.uid] = (
                    comic: comic,
                    discovery: source.discovery,
                  );
                }
              }
              position.exhausted =
                  page.docs.isEmpty ||
                  position.page >= page.pages ||
                  (page.page > 0 && page.page < position.page);
              position.page++;
            } catch (error, stack) {
              failures.add(query);
              firstError ??= error;
              firstStack ??= stack;
            }
          }(),
      ]);
    }
    if (_pending.isEmpty && firstError != null) {
      Error.throwWithStackTrace(firstError!, firstStack!);
    }
    final comics = ranker.rank(
      _pending.values,
      limit: _batchSize,
      discoveryRatio: personalized ? discoveryRatio : 0.4,
      previous: _recent,
      offset: _shown.length,
    );
    for (final comic in comics) {
      _shown.add(comic.uid);
      _pending.remove(comic.uid);
    }
    final tail = [..._recent, ...comics];
    _recent = tail.length > 6 ? tail.sublist(tail.length - 6) : tail;
    return (
      comics: comics,
      hasMore: _pending.isNotEmpty || availableSources().isNotEmpty,
    );
  }

  static _Source _source({
    String? tag,
    String? category,
    String? author,
    ComicSortType sort = ComicSortType.dd,
    bool discovery = false,
  }) => (
    query: (tag: tag, category: category, author: author, sort: sort),
    discovery: discovery,
  );

  static Future<List<HistoryDoc>> _loadFavorites() async {
    try {
      return await LocalFavoritesHelper().getFolderComics(null);
    } catch (error, stack) {
      Log.e(
        'Load recommendation favorites failed',
        error: error,
        stackTrace: stack,
      );
      return [];
    }
  }
}

class _CatalogCursor {
  int page = 1;
  bool exhausted = false;
}
