import 'package:flutter_test/flutter_test.dart';
import 'package:haka_comic/network/models.dart';
import 'package:haka_comic/views/recommendation/recommendation_feedback.dart';
import 'package:haka_comic/views/recommendation/recommendation_ranker.dart';

void main() {
  test('a preview of a finished comic does not outweigh reading progress', () {
    final ranker = _ranker(
      history: [
        _history('preview', 'preview', finished: true),
        _history('read', 'mystery'),
      ],
      progress: {
        'preview': (chapterNo: 1, pageNo: 1),
        'read': (chapterNo: 4, pageNo: 8),
      },
    );

    expect(ranker.tags, ['mystery']);
    final results = ranker.rank(
      [
        (comic: _comic('a-preview', tag: 'preview'), discovery: false),
        (comic: _comic('b-match', tag: ' MYSTERY '), discovery: false),
      ],
      limit: 2,
      discoveryRatio: 0,
    );
    expect(results.first.uid, 'b-match');
  });

  test('reading evidence halves after the configured number of days', () {
    final history = [
      _history('recent', 'z-recent'),
      _history('older1', 'a-older', updatedAt: '2026-01-01 12:00:00'),
      _history('older2', 'a-older', updatedAt: '2026-01-01 12:00:00'),
    ];
    final progress = {
      for (final comic in history) comic.uid: (chapterNo: 4, pageNo: 8),
    };
    expect(
      _ranker(history: history, progress: progress, halfLifeDays: 15).tags,
      ['z-recent', 'a-older'],
    );
    expect(
      _ranker(history: history, progress: progress, halfLifeDays: 30).tags,
      ['a-older', 'z-recent'],
    );
  });

  test(
    'local favorites seed recommendations and similar authors are spaced',
    () {
      final ranker = _ranker(
        favorites: [_history('saved', 'mystery', author: 'writer')],
      );
      final results = ranker.rank(
        [
          (
            comic: _comic('1', tag: 'mystery', author: 'writer'),
            discovery: false,
          ),
          (
            comic: _comic('2', tag: 'mystery', author: 'writer'),
            discovery: false,
          ),
          (
            comic: _comic('3', tag: 'mystery', author: 'another'),
            discovery: false,
          ),
          (comic: _comic('0', tag: 'unrelated'), discovery: false),
        ],
        limit: 4,
        discoveryRatio: 0,
      );

      expect(ranker.hasInterests, true);
      expect(results.take(3).map((comic) => comic.uid).toList(), [
        '1',
        '3',
        '2',
      ]);
    },
  );

  test('exploration is interleaved and an exhausted pool leaves no gaps', () {
    final ranker = _ranker();
    final candidates = [
      for (var i = 1; i <= 5; i++)
        (comic: _comic('regular-$i'), discovery: false),
      (comic: _comic('discovery'), discovery: true),
    ];
    expect(ranker.hasInterests, false);
    final results = ranker.rank(candidates, limit: 5, discoveryRatio: 0.4);
    expect(results.map((comic) => comic.uid).toList(), [
      'regular-1',
      'discovery',
      'regular-2',
      'regular-3',
      'regular-4',
    ]);
    final focused = ranker.rank(candidates, limit: 5, discoveryRatio: 0);
    expect(focused.map((comic) => comic.uid).toList(), [
      'regular-1',
      'regular-2',
      'regular-3',
      'regular-4',
      'regular-5',
    ]);
  });

  test(
    'recent dismissals downrank similar titles without hiding the genre',
    () {
      final ranker = _ranker(
        favorites: [_history('saved', 'mystery')],
        feedback: [
          RecommendationFeedback.fromComic(
            _comic('dismissed', tag: 'mystery', author: 'writer'),
            DateTime.utc(2026, 1, 31, 12),
          ),
        ],
      );
      final results = ranker.rank(
        [
          (
            comic: _comic('repeat', tag: 'Mystery', author: 'writer'),
            discovery: false,
          ),
          (
            comic: _comic('fresh', tag: 'mystery', author: 'another'),
            discovery: false,
          ),
        ],
        limit: 2,
        discoveryRatio: 0,
      );
      expect(results.map((comic) => comic.uid).toList(), ['fresh', 'repeat']);
    },
  );

  test('diversity considers the end of the previous batch', () {
    final ranker = _ranker(
      favorites: [_history('saved', 'mystery', author: 'writer')],
    );
    final followUp = ranker.rank(
      [
        (
          comic: _comic('repeat', tag: 'mystery', author: 'writer'),
          discovery: false,
        ),
        (
          comic: _comic('fresh', tag: 'mystery', author: 'another'),
          discovery: false,
        ),
      ],
      limit: 2,
      discoveryRatio: 0,
      previous: [_comic('shown', tag: 'mystery', author: 'writer')],
    );
    expect(followUp.first.uid, 'fresh');
  });

  test('personal likes promote matching tags and categories', () {
    final liked = _comic(
      'liked',
      tag: 'mystery',
      category: 'detective',
      author: 'writer',
    );
    final candidates = [
      (comic: _comic('a-same-author', author: 'writer'), discovery: false),
      (comic: _comic('b-same-tag', tag: 'Mystery'), discovery: false),
      (
        comic: _comic('c-same-category', category: 'Detective'),
        discovery: false,
      ),
    ];
    final ranker = _ranker(likes: [liked]);
    expect(ranker.tags, ['mystery']);
    expect(ranker.categories, ['detective']);
    expect(ranker.authors, <String>[]);
    expect(
      ranker
          .rank(candidates, limit: 3, discoveryRatio: 0)
          .map((comic) => comic.uid)
          .toList(),
      ['b-same-tag', 'c-same-category', 'a-same-author'],
    );
    expect(
      _ranker().rank(candidates, limit: 1, discoveryRatio: 0).single.uid,
      'a-same-author',
    );
  });
}

RecommendationRanker _ranker({
  List<HistoryDoc> history = const [],
  Map<String, ({int chapterNo, int pageNo})> progress = const {},
  List<HistoryDoc> favorites = const [],
  List<Doc> likes = const [],
  List<RecommendationFeedback> feedback = const [],
  double halfLifeDays = 30,
}) => RecommendationRanker(
  history: history,
  progress: progress,
  favorites: favorites,
  now: DateTime.utc(2026, 1, 31, 12),
  halfLifeDays: halfLifeDays,
  authorWeight: 2,
  likes: likes,
  feedback: feedback,
);

final _cover = ImageDetail(
  fileServer: 'https://example.com',
  path: '/cover.jpg',
  originalName: 'cover.jpg',
);

HistoryDoc _history(
  String uid,
  String tag, {
  String author = '',
  bool finished = false,
  String updatedAt = '2026-01-31 12:00:00',
}) => HistoryDoc(
  id: uid,
  title: uid,
  author: author,
  totalViews: 0,
  totalLikes: 0,
  pagesCount: 100,
  epsCount: 5,
  finished: finished,
  categories: const [],
  thumb: _cover,
  likesCount: 0,
  uid: uid,
  tags: [tag],
  updatedAt: updatedAt,
  createdAt: updatedAt,
);

Doc _comic(String uid, {String? tag, String? category, String author = ''}) =>
    Doc(
      uid: uid,
      title: uid,
      author: author,
      categories: category == null ? const [] : [category],
      tags: tag == null ? const [] : [tag],
      epsCount: 1,
      finished: true,
      likesCount: 0,
      pagesCount: 20,
      thumb: _cover,
      totalViews: 0,
    );
