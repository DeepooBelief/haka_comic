import 'package:material_ui/material_ui.dart';
import 'package:haka_comic/config/app_config.dart';
import 'package:haka_comic/database/history_helper.dart';
import 'package:haka_comic/network/http.dart';
import 'package:haka_comic/network/models.dart';
import 'package:haka_comic/utils/log.dart';
import 'package:haka_comic/widgets/toast.dart';

class LikedAction extends StatefulWidget {
  const LikedAction({super.key, required this.comic});

  final Comic comic;

  @override
  State<LikedAction> createState() => _LikedActionState();
}

class _LikedActionState extends State<LikedAction>
    with SingleTickerProviderStateMixin {
  late bool _isLiked;
  var _saving = false;
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _isLiked = widget.comic.isLiked;
    _controller = AnimationController(
      duration: const Duration(milliseconds: 250),
      vsync: this,
    );
    _animation = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.3), weight: 1),
      TweenSequenceItem(tween: Tween(begin: 1.3, end: 1.0), weight: 1),
    ]).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
  }

  @override
  void didUpdateWidget(LikedAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_saving && !identical(oldWidget.comic, widget.comic)) {
      _isLiked = widget.comic.isLiked;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handlePress() async {
    if (_saving) return;
    final comic = widget.comic;
    final email = AppConf().email;
    var liked = _isLiked;
    setState(() {
      _saving = true;
      _isLiked = !liked;
    });
    _controller.forward(from: 0);

    try {
      final response = await likeComic(comic.id);
      liked = switch (response.action) {
        'like' => true,
        'unlike' => false,
        _ => throw const FormatException('Unexpected comic like response'),
      };
      await HistoryHelper().syncRecommendationLike(
        comic,
        email: email,
        liked: liked,
      );
    } catch (error, stack) {
      Log.e('Like comic error', error: error, stackTrace: stack);
      if (mounted) Toast.show(message: '点赞失败');
    } finally {
      if (mounted) {
        setState(() {
          _isLiked = liked;
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: ScaleTransition(
        scale: _animation,
        child: Icon(_isLiked ? Icons.favorite : Icons.favorite_border),
      ),
      shape: const StadiumBorder(),
      label: const Text('点赞'),
      onPressed: _saving ? null : _handlePress,
    );
  }
}
