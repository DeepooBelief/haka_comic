import 'package:flutter/material.dart';
import 'package:haka_comic/network/models.dart';
import 'package:haka_comic/providers/block_provider.dart';
import 'package:haka_comic/utils/extension.dart';
import 'package:haka_comic/views/comics/common_tmi_list.dart';
import 'package:haka_comic/views/recommendation/recommendation_engine.dart';
import 'package:provider/provider.dart';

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
  final _engine = RecommendationEngine();
  Future<List<Doc>>? _future;

  @override
  void initState() {
    super.initState();
    if (widget.active) _future = _compute();
    widget.refreshSignal?.addListener(_refresh);
  }

  @override
  void didUpdateWidget(PersonalizedRecommendation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshSignal != oldWidget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_refresh);
      widget.refreshSignal?.addListener(_refresh);
    }
    if (widget.active) _future ??= _compute();
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_refresh);
    super.dispose();
  }

  Future<List<Doc>> _compute() =>
      _engine.compute(allowsComic: context.read<BlockProvider>().allowsComic);

  Future<void> _refresh() async {
    final future = _compute();
    setState(() => _future = future);
    try {
      await future;
    } catch (_) {
      // The FutureBuilder displays the failure and provides a retry action.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_future == null) return const SizedBox.shrink();
    return FutureBuilder<List<Doc>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('加载失败: ${snapshot.error}'),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh),
                  label: const Text('重试'),
                ),
              ],
            ),
          );
        }

        final docs = context.filtered(snapshot.data ?? const <Doc>[]);

        if (docs.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_awesome,
                  size: 64,
                  color: context.colorScheme.outline,
                ),
                const SizedBox(height: 12),
                const Text('暂无符合条件的推荐'),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh),
                  label: const Text('刷新'),
                ),
              ],
            ),
          );
        }

        return RefreshIndicator(
          onRefresh: _refresh,
          child: CommonTMIList(comics: docs),
        );
      },
    );
  }
}
