import 'dart:async';

import 'package:flutter/material.dart';
import 'package:haka_comic/network/models.dart';
import 'package:haka_comic/providers/block_provider.dart';
import 'package:haka_comic/utils/log.dart';
import 'package:haka_comic/views/comics/common_tmi_list.dart';
import 'package:haka_comic/views/recommendation/recommendation_engine.dart';
import 'package:haka_comic/views/recommendation/recommendation_feedback.dart';
import 'package:provider/provider.dart';

Future<bool> showRecommendationFeedbackMenu(
  BuildContext context,
  Offset globalPosition,
) async {
  final overlay = Navigator.of(context).overlay?.context.findRenderObject();
  if (overlay is! RenderBox || !overlay.hasSize) return false;
  final colors = Theme.of(context).colorScheme;
  final selected = await showMenu<bool>(
    context: context,
    position: RelativeRect.fromSize(
      overlay.globalToLocal(globalPosition) & Size.zero,
      overlay.size,
    ),
    color: colors.surface,
    items: [
      PopupMenuItem(
        value: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.thumb_down_outlined, color: colors.onSurface),
            const SizedBox(width: 12),
            Flexible(
              child: Text('不感兴趣', style: TextStyle(color: colors.onSurface)),
            ),
          ],
        ),
      ),
    ],
  );
  return selected == true;
}

class PersonalizedRecommendation extends StatefulWidget {
  const PersonalizedRecommendation({
    super.key,
    this.active = true,
    this.refreshSignal,
  });

  final bool active;
  final ValueNotifier<int>? refreshSignal;

  @override
  State<PersonalizedRecommendation> createState() =>
      _PersonalizedRecommendationState();
}

class _PersonalizedRecommendationState
    extends State<PersonalizedRecommendation> {
  final _scroll = ScrollController();
  var _engine = RecommendationEngine();
  final _comics = <Doc>[];
  late var _feedback = RecommendationFeedback.load();
  Future<void> _persisted = Future.value();
  var _started = false;
  var _loading = false;
  var _hasMore = true;
  var _autoLoad = false;
  var _failed = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
    widget.refreshSignal?.addListener(_settingsChanged);
    if (widget.active) unawaited(_load());
  }

  @override
  void didUpdateWidget(PersonalizedRecommendation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshSignal != oldWidget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_settingsChanged);
      widget.refreshSignal?.addListener(_settingsChanged);
    }
    if (widget.active && !_started) unawaited(_load());
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_settingsChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (mounted &&
        widget.active &&
        _autoLoad &&
        _scroll.hasClients &&
        _scroll.position.hasContentDimensions &&
        _scroll.position.extentAfter < 600) {
      unawaited(_load());
    }
  }

  void _checkScrollAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
  }

  Future<void> _settingsChanged() async {
    await _persisted;
    if (!mounted) return;
    _feedback = RecommendationFeedback.load();
    await _load(restart: true);
  }

  Future<void> _load({bool restart = false}) async {
    if (!restart && (_loading || !_hasMore)) return;
    setState(() {
      if (restart) {
        _engine = RecommendationEngine();
        _comics.clear();
        _hasMore = true;
      }
      _started = true;
      _loading = true;
      _autoLoad = false;
      _failed = false;
    });
    if (restart && _scroll.hasClients) _scroll.jumpTo(0);
    final engine = _engine;
    try {
      final batch = await engine.nextBatch(
        allowsComic: context.read<BlockProvider>().allowsComic,
        feedback: _feedback.values.toList(),
      );
      if (!mounted || !identical(engine, _engine)) return;
      setState(() {
        _comics.addAll(
          batch.comics.where((comic) => !_feedback.containsKey(comic.uid)),
        );
        _hasMore = batch.hasMore;
        _autoLoad = batch.comics.isNotEmpty && batch.hasMore;
        _loading = false;
      });
      if (_autoLoad) _checkScrollAfterLayout();
    } catch (error, stack) {
      if (!mounted || !identical(engine, _engine)) return;
      Log.w('Load recommendation feed failed', error: error, stackTrace: stack);
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _saveFeedback() {
    _persisted = RecommendationFeedback.save(_feedback.values)
        .catchError((Object error, StackTrace stack) {
          Log.e(
            'Save recommendation feedback failed',
            error: error,
            stackTrace: stack,
          );
        });
  }

  Future<void> _showFeedbackMenu(ComicBase item, Offset globalPosition) async {
    final selected = await showRecommendationFeedbackMenu(
      context,
      globalPosition,
    );
    if (mounted && widget.active && selected) _dismiss(item);
  }

  void _dismiss(ComicBase item) {
    final index = _comics.indexWhere((comic) => comic.uid == item.uid);
    if (index < 0) return;
    final engine = _engine;
    final comic = _comics[index];
    setState(() {
      _comics.removeAt(index);
      _feedback[item.uid] = RecommendationFeedback.fromComic(
        item,
        DateTime.now(),
      );
      if (_feedback.length > RecommendationFeedback.maxEntries) {
        _feedback.remove(_feedback.keys.first);
      }
    });
    _saveFeedback();
    _checkScrollAfterLayout();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('已减少类似推荐'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              if (!mounted) return;
              setState(() {
                _feedback.remove(item.uid);
                if (identical(engine, _engine)) {
                  _comics.insert(index.clamp(0, _comics.length), comic);
                }
              });
              _saveFeedback();
            },
          ),
        ),
      );
  }

  Widget _footer(bool empty) {
    final Widget content;
    if (_loading) {
      content = const Padding(
        padding: EdgeInsets.all(16),
        child: CircularProgressIndicator(),
      );
    } else if (_failed || _hasMore) {
      content = TextButton(
        onPressed: () => _load(),
        child: Text(_failed ? '加载失败，点此重试' : '继续加载'),
      );
    } else if (empty) {
      content = TextButton(
        onPressed: () => _load(restart: true),
        child: const Text('暂无符合条件的推荐，点此刷新'),
      );
    } else {
      content = const Padding(
        padding: EdgeInsets.all(16),
        child: Text('暂时没有更多推荐'),
      );
    }
    return empty
        ? SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: content),
          )
        : SliverToBoxAdapter(child: Center(child: content));
  }

  @override
  Widget build(BuildContext context) {
    if (!_started) return const SizedBox.shrink();
    final comics = context.filtered(_comics);
    return RefreshIndicator(
      onRefresh: () => _load(restart: true),
      child: CommonTMIList(
        comics: comics,
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        onItemMenuRequested: _showFeedbackMenu,
        footerBuilder: (_) => _footer(comics.isEmpty),
      ),
    );
  }
}
