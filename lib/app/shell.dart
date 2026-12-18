import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../features/player/player_bar.dart';

/// 应用外壳：常驻侧边栏 + 内容区 + 常驻底部悬浮播放器。
/// 页面切换只换中间内容区，外壳永不销毁——这是丝滑的基础。
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const _items = [
    (Icons.explore_rounded, '发现'),
    (Icons.search_rounded, '搜索'),
    (Icons.person_rounded, '我的'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                _Sidebar(
                  currentIndex: navigationShell.currentIndex,
                  onSelect: (index) => navigationShell.goBranch(
                    index,
                    initialLocation: index == navigationShell.currentIndex,
                  ),
                ),
                const VerticalDivider(width: 1, color: Color(0xFFE5E5EA)),
                Expanded(child: navigationShell),
              ],
            ),
          ),
          const PlayerBar(),
        ],
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.currentIndex, required this.onSelect});

  final int currentIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 窄窗口时只显示图标，宽窗口显示图标+文字。
    final compact = MediaQuery.sizeOf(context).width < 760;
    return Container(
      width: compact ? 72 : 216,
      color: Colors.white,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(compact ? 0 : 20, 24, 0, 24),
              child: compact
                  ? Icon(Icons.graphic_eq_rounded,
                      color: theme.colorScheme.primary, size: 30)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.graphic_eq_rounded,
                                color: theme.colorScheme.primary, size: 28),
                            const SizedBox(width: 8),
                            Text('Echo',
                                style: theme.textTheme.headlineMedium),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text('回声音乐', style: theme.textTheme.bodySmall),
                      ],
                    ),
            ),
            for (var i = 0; i < AppShell._items.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                child: _SidebarItem(
                  icon: AppShell._items[i].$1,
                  label: AppShell._items[i].$2,
                  selected: i == currentIndex,
                  compact: compact,
                  onTap: () => onSelect(i),
                ),
              ),
            const Spacer(),
            if (!compact)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'Flutter 骨架 · 丝滑验证版',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color =
        selected ? theme.colorScheme.primary : const Color(0xFF3A3A3C);
    return Material(
      color: selected
          ? theme.colorScheme.primary.withValues(alpha: 0.1)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 0 : 14,
            vertical: 12,
          ),
          child: Row(
            mainAxisAlignment:
                compact ? MainAxisAlignment.center : MainAxisAlignment.start,
            children: [
              Icon(icon, color: color, size: 22),
              if (!compact) ...[
                const SizedBox(width: 12),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
