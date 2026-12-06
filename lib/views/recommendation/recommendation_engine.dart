import 'dart:async';

import 'package:haka_comic/config/app_config.dart';
import 'package:haka_comic/database/history_helper.dart';
import 'package:haka_comic/database/local_favorites_helper.dart';
import 'package:haka_comic/database/read_record_helper.dart';
import 'package:haka_comic/network/http.dart';
import 'package:haka_comic/network/models.dart';
import 'package:haka_comic/utils/log.dart';
import 'package:haka_comic/views/recommendation/recommendation_ranker.dart';
import 'package:pool/pool.dart';

typedef _ComicQuery = ({ComicsPayload payload, bool discovery});

class RecommendationEngine {
  static const _resultLimit = 60;
  static const _tagQueries = 3;
  static const _categoryQueries = 2;

  Future<List<Doc>> compute({required bool Function(Doc) allowsComic}) async {
    final (history, progress, favorites) = await (
      HistoryHelper().queryAllForScoring(),
      ReadRecordHelper().queryAllPageNos(),
      _loadFavorites(),
    ).wait;
    final config = AppConf();
    final discoveryRatio = config.recSerendipity.clamp(0.0, 0.4);
    final ranker = RecommendationRanker(
      history: history.where(allowsComic).toList(),
      progress: progress,
      favorites: favorites.where(allowsComic).toList(),
      now: DateTime.now(),
      halfLifeDays: config.recHalfLife,
      authorWeight: config.recAuthorWeight,
    );
    final excluded = {
      ...history.map((comic) => comic.uid),
      ...progress.keys,
      ...favorites.map((comic) => comic.uid),
    };
    final tags = ranker.tags;
    final categories = ranker.categories;
    final personalized = ranker.hasInterests;
    final sources = <_ComicQuery>[
      for (final tag in tags.take(_tagQueries))
        (payload: ComicsPayload(t: tag, s: ComicSortType.dd), discovery: false),
      for (final category in categories.take(_categoryQueries))
        (
          payload: ComicsPayload(c: category, s: ComicSortType.dd),
          discovery: false,
        ),
      for (final author in ranker.authors.take(1))
        (
          payload: ComicsPayload(a: author, s: ComicSortType.dd),
          discovery: false,
        ),
      if (personalized && discoveryRatio > 0) ...[
        for (final tag in tags.skip(_tagQueries).take(1))
          (
            payload: ComicsPayload(t: tag, s: ComicSortType.dd),
            discovery: true,
          ),
        for (final category in categories.skip(_categoryQueries).take(1))
          (
            payload: ComicsPayload(c: category, s: ComicSortType.dd),
            discovery: true,
          ),
      ],
      if (!personalized || discoveryRatio > 0)
        ..._catalogSources(recentIsDiscovery: personalized),
    ];

    final candidates = <String, RecommendationCandidate>{};
    final pool = Pool(4);
    Object? firstError;
    StackTrace? firstStack;
    var receivedPage = false;

    Future<List<Comics?>> fetchPages(
      List<_ComicQuery> queries,
      int page,
    ) async {
      final responses = await Future.wait([
        for (final query in queries)
          pool.withResource(() async {
            final source = query.payload;
            try {
              final response = await fetchComics(
                ComicsPayload(
                  page: page,
                  t: source.t,
                  c: source.c,
                  a: source.a,
                  s: source.s,
                ),
              );
              receivedPage = true;
              return response.comics;
            } catch (error, stack) {
              firstError ??= error;
              firstStack ??= stack;
              return null;
            }
          }),
      ]);
      for (final (index, response) in responses.indexed) {
        if (response == null) continue;
        final discovery = queries[index].discovery;
        for (final comic in response.docs) {
          if (excluded.contains(comic.uid) || !allowsComic(comic)) continue;
          final previous = candidates[comic.uid];
          if (previous == null || (previous.discovery && !discovery)) {
            candidates[comic.uid] = (comic: comic, discovery: discovery);
          }
        }
      }
      return responses;
    }

    try {
      final firstPages = await fetchPages(sources, 1);
      if (candidates.length < _resultLimit) {
        final moreSources = [
          for (final (index, source) in sources.indexed)
            if ((firstPages[index]?.pages ?? 0) > 1) source,
        ].take(3).toList();
        await fetchPages(moreSources, 2);
      }
      if (candidates.isEmpty && personalized && discoveryRatio == 0) {
        await fetchPages(_catalogSources(recentIsDiscovery: false), 1);
      }
      if (!receivedPage && firstError != null) {
        Error.throwWithStackTrace(firstError!, firstStack!);
      }
      return ranker.rank(
        candidates.values,
        limit: _resultLimit,
        discoveryRatio: personalized ? discoveryRatio : 0.4,
      );
    } finally {
      await pool.close();
    }
  }

  static List<_ComicQuery> _catalogSources({
    required bool recentIsDiscovery,
  }) => [
    (payload: ComicsPayload(s: ComicSortType.dd), discovery: recentIsDiscovery),
    (payload: ComicsPayload(s: ComicSortType.ld), discovery: true),
  ];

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
