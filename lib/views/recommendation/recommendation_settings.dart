import 'package:flutter/material.dart';
import 'package:haka_comic/config/app_config.dart';

/// Shows the recommendation algorithm settings as a modal bottom sheet.
/// Returns `true` if the user saved changes (caller should refresh the feed).
Future<bool?> showRecommendationSettings(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _RecommendationSettingsSheet(),
  );
}

class _RecommendationSettingsSheet extends StatefulWidget {
  const _RecommendationSettingsSheet();

  @override
  State<_RecommendationSettingsSheet> createState() =>
      _RecommendationSettingsSheetState();
}

class _RecommendationSettingsSheetState
    extends State<_RecommendationSettingsSheet> {
  late double _halfLife;
  late double _serendipity;
  late double _authorWeight;

  @override
  void initState() {
    super.initState();
    _halfLife = AppConf().recHalfLife;
    _serendipity = AppConf().recSerendipity;
    _authorWeight = AppConf().recAuthorWeight;
  }

  void _resetToDefaults() {
    setState(() {
      _halfLife = 30.0;
      _serendipity = 0.15;
      _authorWeight = 2.0;
    });
  }

  void _save() {
    AppConf().recHalfLife = _halfLife;
    AppConf().recSerendipity = _serendipity;
    AppConf().recAuthorWeight = _authorWeight;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text('推荐算法设置', style: theme.textTheme.titleLarge),
            const SizedBox(height: 20),

            // --- Recency half-life ---
            _SectionLabel(
              label: '时效衰减',
              value: '${_halfLife.round()} 天',
              tooltip: '近 N 天内阅读的作品权重衰减到 50%。数值越小越偏向近期阅读，越大则历史记录影响更持久。',
            ),
            Slider(
              min: 7,
              max: 90,
              divisions: 83,
              value: _halfLife,
              label: '${_halfLife.round()} 天',
              onChanged: (v) => setState(() => _halfLife = v.roundToDouble()),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: const [
                Text('7 天（偏近期）', style: TextStyle(fontSize: 12)),
                Text('90 天（历史优先）', style: TextStyle(fontSize: 12)),
              ],
            ),
            const SizedBox(height: 20),

            // --- Serendipity ratio ---
            _SectionLabel(
              label: '探索比例',
              value: '${(_serendipity * 100).round()}%',
              tooltip: '推荐列表中随机插入"相邻兴趣"内容的比例，用于发现你可能感兴趣的新领域。',
            ),
            Slider(
              min: 0,
              max: 0.4,
              divisions: 8,
              value: _serendipity,
              label: '${(_serendipity * 100).round()}%',
              onChanged: (v) => setState(
                () => _serendipity = (v * 20).round() / 20,
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: const [
                Text('0%（纯偏好）', style: TextStyle(fontSize: 12)),
                Text('40%（多样探索）', style: TextStyle(fontSize: 12)),
              ],
            ),
            const SizedBox(height: 20),

            // --- Author weight ---
            _SectionLabel(
              label: '作者权重',
              value: '×${_authorWeight.toStringAsFixed(1)}',
              tooltip: '候选作品匹配到你偏爱作者时的额外加分倍数。越高则同作者新作品越优先出现。',
            ),
            Slider(
              min: 1,
              max: 4,
              divisions: 6,
              value: _authorWeight,
              label: '×${_authorWeight.toStringAsFixed(1)}',
              onChanged: (v) => setState(
                () => _authorWeight = (v * 2).round() / 2,
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: const [
                Text('×1.0（不强调）', style: TextStyle(fontSize: 12)),
                Text('×4.0（强调作者）', style: TextStyle(fontSize: 12)),
              ],
            ),
            const SizedBox(height: 28),

            // --- Buttons ---
            Row(
              children: [
                OutlinedButton(
                  onPressed: _resetToDefaults,
                  child: const Text('恢复默认'),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.refresh),
                  label: const Text('保存并刷新'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({
    required this.label,
    required this.value,
    required this.tooltip,
  });

  final String label;
  final String value;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(label, style: theme.textTheme.titleSmall),
        const SizedBox(width: 6),
        Tooltip(
          message: tooltip,
          child: Icon(
            Icons.help_outline,
            size: 15,
            color: theme.colorScheme.outline,
          ),
        ),
        const Spacer(),
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}
