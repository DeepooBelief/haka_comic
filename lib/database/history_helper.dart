import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:haka_comic/database/utils.dart';
import 'package:haka_comic/network/models.dart';
import 'package:haka_comic/utils/log.dart';
import 'package:sqlite_async/sqlite_async.dart';

const _historyPageSize = 20;
const _historySelectColumns = '''
  cid,
  title,
  author,
  total_views,
  total_likes,
  pages_count,
  eps_count,
  finished,
  categories,
  file_server,
  path,
  original_name,
  likes_count,
  created_at,
  updated_at,
  tags
''';

final migrations = SqliteMigrations()
  ..add(
    SqliteMigration(1, (tx) async {
      await tx.execute('''
          CREATE TABLE IF NOT EXISTS history (
            id INTEGER PRIMARY KEY,
            cid TEXT UNIQUE NOT NULL,
            title TEXT NOT NULL,
            author TEXT,
            total_views INTEGER DEFAULT 0,
            total_likes INTEGER,
            pages_count INTEGER DEFAULT 0,
            eps_count INTEGER DEFAULT 0,
            finished INTEGER DEFAULT 0,
            categories TEXT NOT NULL,
            file_server TEXT NOT NULL,
            path TEXT NOT NULL,
            original_name TEXT NOT NULL,
            likes_count INTEGER DEFAULT 0,
            created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
            updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
          )
        ''');

      await tx.execute('''
          CREATE TRIGGER IF NOT EXISTS update_history_timestamp 
          AFTER UPDATE ON history 
          BEGIN
            UPDATE history SET updated_at = CURRENT_TIMESTAMP WHERE id = OLD.id;
          END;
        ''');

      await tx.execute('''
          CREATE INDEX IF NOT EXISTS idx_updated_at ON history (updated_at);
        ''');
    }),
  )
  ..add(
    SqliteMigration(2, (tx) async {
      await tx.execute('''
          ALTER TABLE history ADD COLUMN tags TEXT DEFAULT '[]';
        ''');
    }),
  )
  ..add(
    SqliteMigration(3, (tx) async {
      await tx.execute('DROP TRIGGER IF EXISTS update_history_timestamp;');
      await tx.execute('DROP INDEX IF EXISTS idx_updated_at;');
      await tx.execute('''
          CREATE INDEX IF NOT EXISTS idx_history_updated_at_cid 
          ON history(updated_at DESC, cid DESC);
        ''');
    }),
  )
  ..add(
    SqliteMigration(4, (tx) async {
      await tx.execute('''
        CREATE TABLE IF NOT EXISTS recommendation_likes (
          account TEXT NOT NULL,
          cid TEXT NOT NULL,
          comic_json TEXT,
          observed_at INTEGER NOT NULL,
          PRIMARY KEY (account, cid)
        )
        ''');
    }),
  );

class HistoryPageResult {
  final List<HistoryDoc> comics;
  final bool hasMore;
  final int page;

  const HistoryPageResult({
    required this.comics,
    required this.hasMore,
    required this.page,
  });

  static const empty = HistoryPageResult(comics: [], hasMore: false, page: 0);
}

class HistoryHelper with ChangeNotifier, DbBackupMixin {
  HistoryHelper._create();

  static final _instance = HistoryHelper._create();

  factory HistoryHelper() => _instance;

  @override
  String get dbName => 'history.db';

  @override
  Future<void> initialize() async {
    super.initialize();
    await migrations.migrate(db);
  }

  HistoryChangeEvent? _lastEvent;

  HistoryChangeEvent? get lastEvent => _lastEvent;

  Future<void> insert(Comic comic) async {
    await db.writeTransaction((tx) async {
      await tx.execute(
        '''
        INSERT INTO history (
          cid,
          title,
          author,
          total_views,
          total_likes,
          pages_count,
          eps_count,
          finished,
          categories,
          file_server,
          path,
          original_name,
          likes_count,
          tags
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(cid) DO UPDATE SET
          title = excluded.title,
          author = excluded.author,
          total_views = excluded.total_views,
          total_likes = excluded.total_likes,
          pages_count = excluded.pages_count,
          eps_count = excluded.eps_count,
          finished = excluded.finished,
          categories = excluded.categories,
          file_server = excluded.file_server,
          path = excluded.path,
          original_name = excluded.original_name,
          likes_count = excluded.likes_count,
          tags = excluded.tags,
          updated_at = CURRENT_TIMESTAMP
        ''',
        [
          comic.id,
          comic.title,
          comic.author,
          comic.totalViews,
          comic.totalLikes,
          comic.pagesCount,
          comic.epsCount,
          comic.finished ? 1 : 0,
          jsonEncode(comic.categories),
          comic.thumb.fileServer,
          comic.thumb.path,
          comic.thumb.originalName,
          comic.likesCount,
          jsonEncode(comic.tags),
        ],
      );
    });
    _lastEvent = InsertEvent(comic);
    notifyListeners();
  }

  Future<void> delete(String id) async {
    await db.execute('DELETE FROM history WHERE cid = ?', [id]);
    _lastEvent = DeleteEvent(id);
    notifyListeners();
  }

  Future<void> deleteAll() async {
    await db.execute('DELETE FROM history');
    _lastEvent = const DeleteAllEvent();
    notifyListeners();
  }

  Future<List<HistoryDoc>> query(int page) async {
    final result = await db.getAll(
      '''
      SELECT $_historySelectColumns
      FROM history
      ORDER BY updated_at DESC, cid DESC
      LIMIT ? OFFSET ?
      ''',
      [_historyPageSize, (page - 1) * _historyPageSize],
    );

    return result.map(_toHistoryDoc).toList();
  }

  Future<HistoryPageResult> queryPage(int page) async {
    final result = await db.getAll(
      '''
      SELECT $_historySelectColumns
      FROM history
      ORDER BY updated_at DESC, cid DESC
      LIMIT ? OFFSET ?
      ''',
      [_historyPageSize + 1, (page - 1) * _historyPageSize],
    );

    final hasMore = result.length > _historyPageSize;
    final comics = result.take(_historyPageSize).map(_toHistoryDoc).toList();
    return HistoryPageResult(comics: comics, hasMore: hasMore, page: page);
  }

  Future<int> count() async {
    final result = await db.get('SELECT COUNT(*) AS count FROM history');
    return result['count'] as int;
  }

  Future<Map<String, int>> queryAllTags() async {
    final result = await db.getAll('SELECT tags FROM history');
    final counts = <String, int>{};
    for (final row in result) {
      final tags = (jsonDecode(row['tags'] as String? ?? '[]') as List)
          .cast<String>();
      for (final tag in tags) {
        if (tag.isNotEmpty) counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    return counts;
  }

  Future<List<HistoryDoc>> queryAllForScoring() async {
    final result = await db.getAll(
      'SELECT $_historySelectColumns FROM history',
    );
    return result.map(_toHistoryDoc).toList();
  }

  Future<void> syncRecommendationLike(
    Comic comic, {
    required String email,
    required bool liked,
    DateTime? detailRequestedAt,
  }) async {
    final account = _recommendationAccount(email);
    // Ignore a detail response that started before a confirmed toggle.
    final observedAt =
        (detailRequestedAt ?? DateTime.now()).microsecondsSinceEpoch;
    try {
      if (!liked && detailRequestedAt != null) {
        await db.execute(
          '''
          UPDATE recommendation_likes
          SET comic_json = NULL, observed_at = ?
          WHERE account = ? AND cid = ? AND observed_at <= ?
          ''',
          [observedAt, account, comic.id, observedAt],
        );
        return;
      }
      final doc = liked
          ? Doc(
              uid: comic.id,
              title: comic.title,
              author: comic.author ?? '',
              categories: comic.categories,
              epsCount: comic.epsCount,
              finished: comic.finished,
              likesCount: comic.likesCount,
              pagesCount: comic.pagesCount,
              thumb: comic.thumb,
              totalLikes: comic.totalLikes,
              totalViews: comic.totalViews,
              tags: comic.tags,
            )
          : null;
      await db.execute(
        '''
        INSERT INTO recommendation_likes (account, cid, comic_json, observed_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(account, cid) DO UPDATE SET
          comic_json = excluded.comic_json, observed_at = excluded.observed_at
        WHERE excluded.observed_at >= recommendation_likes.observed_at
        ''',
        [
          account,
          comic.id,
          doc == null ? null : jsonEncode(doc.toJson()),
          observedAt,
        ],
      );
    } catch (error, stack) {
      Log.e(
        'Store recommendation like failed',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<List<Doc>> queryRecommendationLikes(String email) async {
    try {
      final rows = await db.getAll(
        'SELECT comic_json FROM recommendation_likes WHERE account = ? AND comic_json IS NOT NULL ORDER BY observed_at, cid',
        [_recommendationAccount(email)],
      );
      return [
        for (final row in rows)
          Doc.fromJson(
            jsonDecode(row['comic_json'] as String) as Map<String, dynamic>,
          ),
      ];
    } catch (error, stack) {
      Log.e(
        'Read recommendation likes failed',
        error: error,
        stackTrace: stack,
      );
      return [];
    }
  }

  static String _recommendationAccount(String email) =>
      sha256.convert(utf8.encode(email.trim().toLowerCase())).toString();

  Future<String?> getFirstId() async {
    final row = await db.get('''
      SELECT
        cid
      FROM
        history
      ORDER BY
        updated_at DESC,
        cid DESC
        LIMIT 1
      ''');
    if (row.isEmpty) return null;
    return row['cid'];
  }

  @override
  Future<void> restore(File file) async {
    await super.restore(file);
    await Future.delayed(const Duration(milliseconds: 100));
    _lastEvent = const RestoreEvent();
    notifyListeners();
  }

  HistoryDoc _toHistoryDoc(Map<String, dynamic> row) {
    return HistoryDoc.fromJson({
      "id": row["cid"],
      "title": row["title"],
      "author": row["author"],
      "totalViews": row["total_views"],
      "totalLikes": row["total_likes"],
      "pagesCount": row["pages_count"],
      "epsCount": row["eps_count"],
      "finished": row["finished"] == 1,
      "categories": jsonDecode(row["categories"] ?? '[]'),
      "thumb": {
        "fileServer": row["file_server"],
        "path": row["path"],
        "originalName": row["original_name"],
      },
      "likesCount": row["likes_count"],
      "_id": row["cid"],
      "updatedAt": row["updated_at"],
      "createdAt": row["created_at"],
      "tags": jsonDecode(row["tags"] ?? '[]'),
    });
  }
}

sealed class HistoryChangeEvent {
  const HistoryChangeEvent();
}

final class DeleteEvent extends HistoryChangeEvent {
  final String id;
  const DeleteEvent(this.id);
}

final class DeleteAllEvent extends HistoryChangeEvent {
  const DeleteAllEvent();
}

final class InsertEvent extends HistoryChangeEvent {
  final Comic comic;
  const InsertEvent(this.comic);
}

final class RestoreEvent extends HistoryChangeEvent {
  const RestoreEvent();
}
