import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/core_providers.dart';
import '../widgets/app_drawer.dart';
import 'bills_tab.dart';
import 'friends_tab.dart';
import 'groups_tab.dart';
import 'notifications_screen.dart';
import '../providers/data_providers.dart';

/// Standard Material navigation: calm, predictable, and accessible.
/// The IndexedStack preserves each tab's list scroll and provider state.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  static const _tabs = [
    BillsTab(),
    GroupsTab(),
    FriendsTab(),
    NotificationsScreen(embedded: true),
  ];

  /// Position of the Activity tab, which carries the unread badge.
  static const _activityIndex = 3;

  static const _items = <({IconData icon, IconData active, String label})>[
    (
      icon: Icons.space_dashboard_outlined,
      active: Icons.space_dashboard_rounded,
      label: 'Home'
    ),
    (
      icon: Icons.groups_outlined,
      active: Icons.groups_rounded,
      label: 'Groups'
    ),
    (
      icon: Icons.people_outline_rounded,
      active: Icons.people_rounded,
      label: 'Friends'
    ),
    (
      icon: Icons.notifications_none_rounded,
      active: Icons.notifications_rounded,
      label: 'Activity'
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(tabIndexProvider);
    final unreadCount = ref.watch(unreadCountProvider);
    final scheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 760;

    return Scaffold(
      key: splitwizeScaffoldKey,
      drawer: const SplitwizeDrawer(),
      body: wide
          ? Row(children: [
              SafeArea(
                child: NavigationRail(
                  selectedIndex: selected,
                  onDestinationSelected:
                      ref.read(tabIndexProvider.notifier).set,
                  labelType: NavigationRailLabelType.all,
                  backgroundColor: scheme.surfaceContainerLowest,
                  indicatorColor: scheme.primaryContainer,
                  selectedIconTheme: IconThemeData(color: scheme.primary),
                  selectedLabelTextStyle: TextStyle(
                    color: scheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                  destinations: [
                    for (var i = 0; i < _items.length; i++)
                      NavigationRailDestination(
                        icon:
                            _navIcon(_items[i].icon, i == _activityIndex ? unreadCount : 0),
                        selectedIcon: _navIcon(
                            _items[i].active, i == _activityIndex ? unreadCount : 0),
                        label: Text(_items[i].label),
                      ),
                  ],
                ),
              ),
              VerticalDivider(width: 1, color: scheme.outlineVariant),
              Expanded(child: _TabBody(selected: selected)),
            ])
          : _TabBody(selected: selected),
      bottomNavigationBar: wide
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: SafeArea(
                top: false,
                child: NavigationBar(
                  selectedIndex: selected,
                  onDestinationSelected:
                      ref.read(tabIndexProvider.notifier).set,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  destinations: [
                    for (var i = 0; i < _items.length; i++)
                      NavigationDestination(
                        icon:
                            _navIcon(_items[i].icon, i == _activityIndex ? unreadCount : 0),
                        selectedIcon: _navIcon(
                            _items[i].active, i == _activityIndex ? unreadCount : 0),
                        label: _items[i].label,
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  static Widget _navIcon(IconData icon, int pending) => Badge(
        isLabelVisible: pending > 0,
        label: Text('$pending'),
        child: Icon(icon),
      );
}


/// Keep scroll positions, selection and form state across destination changes.
/// Only the visible tab ticks. A tab change never duplicates a screen.
class _TabBody extends StatefulWidget {
  const _TabBody({required this.selected});
  final int selected;

  @override
  State<_TabBody> createState() => _TabBodyState();
}

class _TabBodyState extends State<_TabBody> with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );

  @override
  void didUpdateWidget(_TabBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != oldWidget.selected) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _motion.value = 1;
      } else {
        _motion.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = _motion.drive(CurveTween(curve: Curves.easeOutCubic));
    return FadeTransition(
      opacity: Tween(begin: .62, end: 1.0).animate(curve),
      child: SlideTransition(
        position: Tween(begin: const Offset(0, .014), end: Offset.zero)
            .animate(curve),
        child: IndexedStack(
          index: widget.selected,
          children: [
            for (var i = 0; i < HomeShell._tabs.length; i++)
              TickerMode(
                  enabled: widget.selected == i, child: HomeShell._tabs[i]),
          ],
        ),
      ),
    );
  }
}
