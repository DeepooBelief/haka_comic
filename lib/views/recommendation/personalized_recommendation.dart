import 'package:flutter/material.dart';
import 'package:haka_comic/network/models.dart';
import 'package:haka_comic/utils/extension.dart';
import 'package:haka_comic/views/comics/common_tmi_list.dart';
import 'package:haka_comic/views/recommendation/recommendation_engine.dart';

class PersonalizedRecommendation extends StatefulWidget {
  const PersonalizedRecommendation({super.key, this.refreshSignal});

  final ValueNotifier<int>? refreshSignal;

  @override
  State<PersonalizedRecommendation> createState() =>
      _PersonalizedRecommendationState();
}

class _PersonalizedRecommendationState
    extends State<PersonalizedRecommendation> {
  late Future<List<Doc>> _future;

  @override
  void initState() {
    super.initState();
    _future = RecommendationEngine().compute();
    widget.refreshSignal?.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    setState(() {
      _future = RecommendationEngine().compute();
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Doc>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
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

        final docs = snapshot.data ?? [];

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
                const Text('暂无推荐，多读几本后再来看看'),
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
          onRefresh: () async => _refresh(),
          child: CommonTMIList(
            comics: docs,
          ),
        );
      },
    );
  }
}
