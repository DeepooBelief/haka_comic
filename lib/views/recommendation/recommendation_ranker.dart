import 'dart:math';

import 'package:haka_comic/network/models.dart';
import 'package:haka_comic/views/recommendation/recommendation_feedback.dart';

typedef RecommendationCandidate = ({Doc comic, bool discovery});

class RecommendationRanker {
  RecommendationRanker({
    required List<HistoryDoc> history,
    required Map<String, ({int chapterNo, int pageNo})> progress,
    required List<HistoryDoc> favorites,
    required DateTime now,
    required double halfLifeDays,
    required double authorWeight,
    Iterable<Doc> likes = const [],
    Iterable<RecommendationFeedback> feedback = const [],
  }) : _authorWeight = authorWeight.clamp(1.0, 4.0) {
    final today = now.toUtc();
    final halfLife = halfLifeDays.clamp(1.0, 365.0);
    for (final comic in history) {
      final position = progress[comic.uid];
      if (position == null) continue;
      final depth = _readingDepth(comic, position);
      if (depth == 0) continue;
      final updated =
          _parseHistoryDate(comic.updatedAt) ??
          _parseHistoryDate(comic.createdAt);
      final ageDays = updated == null
          ? halfLife
          : max(0.0, today.difference(updated).inMinutes / 1440);
      final recency = pow(0.5, ageDays / halfLife).toDouble();
      _learn(comic, depth * recency);
    }
    for (final comic in favorites) {
      _learn(comic, 1.5);
    }
    final favoriteIds = favorites.map((comic) => comic.uid).toSet();
    for (final comic in likes) {
      if (favoriteIds.contains(comic.uid)) continue;
      _tags.learn(comic.tags, 1.25);
      _categories.learn(comic.categories, 1.25);
    }
    for (final item in feedback) {
      final days = max(0, today.difference(item.dismissedAt).inDays);
      final weight = pow(0.5, days / 45).toDouble();
      _dismissedTags.learn(item.tags, weight);
      _dismissedCategories.learn(item.categories, weight);
      _dismissedAuthors.learn([item.author], weight);
    }
  }

  static final _sqliteDate = RegExp(
    r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d(?:\.\d+)?$',
  );
  final double _authorWeight;
  final _tags = _Interests();
  final _categories = _Interests();
  final _authors = _Interests();
  final _dismissedTags = _Interests();
  final _dismissedCategories = _Interests();
  final _dismissedAuthors = _Interests();

  List<String> get tags => _tags.terms(_dismissedTags);
  List<String> get categories => _categories.terms(_dismissedCategories);
  List<String> get authors => _authors.terms(_dismissedAuthors);
  bool get hasInterests =>
      tags.isNotEmpty || categories.isNotEmpty || authors.isNotEmpty;

  static DateTime? _parseHistoryDate(String raw) =>
      DateTime.tryParse(_sqliteDate.hasMatch(raw) ? '${raw}Z' : raw);

  static double _readingDepth(
    Doc comic,
    ({int chapterNo, int pageNo}) position,
  ) {
    final chapters = max(
      1,
      comic.epsCount > 0 ? comic.epsCount : position.chapterNo,
    );
    final totalPages = max(
      chapters,
      comic.pagesCount > 0 ? comic.pagesCount : chapters * 20,
    );
    final pagesPerChapter = totalPages / chapters;
    final chapter = position.chapterNo.clamp(1, chapters);
    final page = (position.pageNo + 1).clamp(1.0, pagesPerChapter);
    // The reader starts at page zero. A brief preview carries no taste signal.
    if (chapter == 1 && page <= 2) return 0;
    final pagesRead = (chapter - 1) * pagesPerChapter + page;
    return 0.65 * sqrt(pagesRead / totalPages) +
        0.35 * (1 - exp(-pagesRead / 20));
  }

  void _learn(Doc comic, double weight) {
    _tags.learn(comic.tags, weight);
    _categories.learn(comic.categories, weight);
    _authors.learn([comic.author], weight);
  }

  List<Doc> rank(
    Iterable<RecommendationCandidate> candidates, {
    required int limit,
    required double discoveryRatio,
    List<Doc> previous = const [],
    int offset = 0,
  }) {
    final ratio = discoveryRatio.clamp(0.0, 1.0);
    final remaining = <_RankedComic>[
      for (final candidate in candidates)
        _RankedComic(
          candidate,
          score:
              0.56 * _tags.match(candidate.comic.tags) +
              0.28 * _categories.match(candidate.comic.categories) +
              0.16 * _authorWeight * _authors.match([candidate.comic.author]) +
              0.12 * _quality(candidate.comic) -
              0.42 * _dismissedTags.match(candidate.comic.tags) -
              0.18 * _dismissedCategories.match(candidate.comic.categories) -
              0.20 * _dismissedAuthors.match([candidate.comic.author]),
        ),
    ];
    final selected = <_RankedComic>[];
    final recent = [
      for (final comic in previous.skip(max(0, previous.length - 6)))
        _RankedComic((comic: comic, discovery: false), score: 0),
    ];
    while (selected.length < limit && remaining.isNotEmpty) {
      final position = offset + selected.length;
      final discoverySlot =
          ((position + 1) * ratio).round() > (position * ratio).round();
      final pick =
          _bestCandidate(remaining, recent, discoverySlot) ??
          _bestCandidate(remaining, recent, !discoverySlot)!;
      final item = remaining.removeAt(pick);
      selected.add(item);
      recent.add(item);
      if (recent.length > 6) recent.removeAt(0);
    }
    return [for (final item in selected) item.candidate.comic];
  }

  static int? _bestCandidate(
    List<_RankedComic> candidates,
    List<_RankedComic> recent,
    bool discovery,
  ) {
    int? bestIndex;
    var bestScore = double.negativeInfinity;
    for (var i = 0; i < candidates.length; i++) {
      final item = candidates[i];
      if (item.candidate.discovery != discovery) continue;
      final score = item.score - item.repetitionPenalty(recent);
      if (bestIndex == null ||
          score > bestScore ||
          (score == bestScore &&
              item.candidate.comic.uid.compareTo(
                    candidates[bestIndex].candidate.comic.uid,
                  ) <
                  0)) {
        bestIndex = i;
        bestScore = score;
      }
    }
    return bestIndex;
  }

  static double _quality(Doc comic) {
    final likes = max(0, max(comic.totalLikes ?? 0, comic.likesCount));
    final popularity = (log(1 + likes) / log(4001)).clamp(0.0, 1.0);
    // Smooth the like rate so that a handful of views cannot dominate.
    final likeRate = (4 * (likes + 10) / (max(comic.totalViews, likes) + 200))
        .clamp(0.0, 1.0);
    return 0.6 * popularity + 0.4 * likeRate;
  }
}

String _normalize(String label) => label.trim().toLowerCase();

Set<String> _labels(Iterable<String> labels) =>
    labels.map(_normalize).where((label) => label.isNotEmpty).toSet();

class _Interests {
  static const _minimumQueryWeight = 0.08;
  final _entries = <String, ({String query, double weight})>{};

  List<String> terms(_Interests dismissed) {
    final ranked =
        _entries.entries
            .map(
              (entry) => (
                query: entry.value.query,
                weight:
                    entry.value.weight -
                    (dismissed._entries[entry.key]?.weight ?? 0) * 0.65,
              ),
            )
            .where((entry) => entry.weight >= _minimumQueryWeight)
            .toList()
          ..sort((a, b) {
            final order = b.weight.compareTo(a.weight);
            return order == 0 ? a.query.compareTo(b.query) : order;
          });
    return [for (final entry in ranked) entry.query];
  }

  void learn(Iterable<String> labels, double weight) {
    final unique = <String, String>{};
    for (final raw in labels) {
      final key = _normalize(raw);
      if (key.isNotEmpty) unique[key] = raw.trim();
    }
    if (unique.isEmpty || weight <= 0) return;
    final contribution = weight / sqrt(unique.length);
    for (final label in unique.entries) {
      final previous = _entries[label.key];
      _entries[label.key] = (
        query: previous?.query ?? label.value,
        weight: (previous?.weight ?? 0) + contribution,
      );
    }
  }

  double match(Iterable<String> labels) {
    final unique = _labels(labels);
    if (unique.isEmpty) return 0;
    var sum = 0.0;
    var strongest = 0.0;
    for (final label in unique) {
      final weight = _entries[label]?.weight ?? 0;
      final affinity = weight / (weight + 1.5);
      sum += affinity;
      strongest = max(strongest, affinity);
    }
    return 0.65 * strongest + 0.35 * sum / unique.length;
  }
}

class _RankedComic {
  _RankedComic(this.candidate, {required this.score})
    : author = _normalize(candidate.comic.author),
      tags = _labels(candidate.comic.tags),
      categories = _labels(candidate.comic.categories);

  final RecommendationCandidate candidate;
  final double score;
  final String author;
  final Set<String> tags;
  final Set<String> categories;

  double repetitionPenalty(List<_RankedComic> recent) {
    var penalty = 0.0;
    for (final previous in recent) {
      final sameAuthor = author.isNotEmpty && author == previous.author;
      final compareTags = tags.isNotEmpty && previous.tags.isNotEmpty;
      final a = compareTags ? tags : categories;
      final b = compareTags ? previous.tags : previous.categories;
      final shared = a.where(b.contains).length;
      final similarity = shared == 0
          ? 0.0
          : shared / (a.length + b.length - shared);
      penalty = max(
        penalty,
        (sameAuthor ? 0.18 : 0) + (compareTags ? 0.17 : 0.06) * similarity,
      );
    }
    return penalty;
  }
}
