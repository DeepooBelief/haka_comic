import 'package:flutter/material.dart';
import 'package:haka_comic/router/aware_page_wrapper.dart';
import 'package:haka_comic/utils/ui.dart';
import 'package:haka_comic/views/categories/categories.dart';
import 'package:haka_comic/views/home/navigation.dart';
import 'package:haka_comic/views/mine/mine.dart';
import 'package:haka_comic/views/recommendation/personalized_recommendation.dart';

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int _selectedIndex = 0;
  final _recRefreshSignal = ValueNotifier(0);

  @override
  void dispose() {
    _recRefreshSignal.dispose();
    super.dispose();
  }

  Widget _buildAppNavigationBar() => AppNavigationBar(
    selectedIndex: _selectedIndex,
    onDestinationSelected: (int index) {
      setState(() {
        _selectedIndex = index;
      });
    },
  );

  @override
  Widget build(BuildContext context) {
    return RouteAwarePageWrapper(
      builder: (context, isRouteAnimationCompleted) {
        return Scaffold(
          extendBodyBehindAppBar: _selectedIndex == 1,
          appBar: UiMode.m1(context)
              ? AppHeaderBar(
                  selectedIndex: _selectedIndex,
                  onRefreshRecommendation: () =>
                      _recRefreshSignal.value++,
                )
              : null,
          body: Row(
            children: [
              if (!UiMode.m1(context)) _buildAppNavigationBar(),
              Expanded(
                child: IndexedStack(
                  index: _selectedIndex,
                  children: [
                    Categories(
                      isRouteAnimationCompleted: isRouteAnimationCompleted,
                    ),
                    PersonalizedRecommendation(
                      refreshSignal: _recRefreshSignal,
                    ),
                    const Mine(),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: UiMode.m1(context)
              ? _buildAppNavigationBar()
              : null,
        );
      },
    );
  }
}
