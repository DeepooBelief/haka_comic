import 'dart:convert';

import 'package:haka_comic/network/models.dart';
import 'package:haka_comic/utils/shared_preferences_util.dart';

class RecommendationFeedback {
  RecommendationFeedback.fromComic(ComicBase comic, DateTime now)
    : id = comic.uid,
      tags = List.of(comic.tags),
      categories = List.of(comic.categories),
      author = comic.author,
      dismissedAt = now.toUtc();

  RecommendationFeedback._(Map<String, dynamic> json)
    : id = json['id'] as String,
      tags = (json['tags'] as List).whereType<String>().toList(),
      categories = (json['categories'] as List).whereType<String>().toList(),
      author = json['author'] as String,
      dismissedAt = DateTime.parse(json['dismissedAt'] as String);

  static const maxEntries = 100;
  static const _key = 'recommendationDismissals';
  static Future<void> _writes = Future.value();

  final String id;
  final List<String> tags;
  final List<String> categories;
  final String author;
  final DateTime dismissedAt;

  static Map<String, RecommendationFeedback> load() {
    final entries = SharedPreferencesUtil.prefsWithCache.getStringList(_key);
    final feedback = <String, RecommendationFeedback>{};
    for (final entry in entries ?? const <String>[]) {
      try {
        final item = RecommendationFeedback._(
          jsonDecode(entry) as Map<String, dynamic>,
        );
        feedback[item.id] = item;
      } catch (_) {
        // Skip an unreadable entry without losing other feedback.
      }
    }
    return feedback;
  }

  static Future<void> save(Iterable<RecommendationFeedback> feedback) {
    final entries = [
      for (final item in feedback)
        jsonEncode({
          'id': item.id,
          'tags': item.tags,
          'categories': item.categories,
          'author': item.author,
          'dismissedAt': item.dismissedAt.toIso8601String(),
        }),
    ];
    final write = _writes.then(
      (_) => SharedPreferencesUtil.prefsWithCache.setStringList(_key, entries),
    );
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }
}
