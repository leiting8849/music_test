import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../features/player/player_bar.dart';
import 'theme.dart';

/// 应用外壳：常驻侧边栏 + 内容区 + 常驻底部悬浮播放器。
/// 页面切换只换中间内容区，外壳永不销毁——这是丝滑的基础。
///
/// 布局上播放器在 Column 内占位（不是悬浮覆盖），
/// 内容区不会被播放器遮挡；各页再留足底部 padding 即可。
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
        // 小高度窗口时侧边栏可滚动不溢出；够高时 Spacer 把小字推到底。
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: constraints.maxWidth,
                  minHeight: constraints.maxHeight,
                ),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
            Padding(
              padding: EdgeInsets.fromLTRB(compact ? 0 : 20, 24, 0, 24),
              child: compact
                  ? Tooltip(
                      message: 'Echo 回声音乐',
                      child: Icon(Icons.graphic_eq_rounded,
                          color: echoAccent, size: 30),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.graphic_eq_rounded,
                                color: echoAccent, size: 28),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Echo',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.headlineMedium,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '回声音乐',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: echoTextMuted,
                          ),
                        ),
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
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: echoTextMuted,
                  ),
                ),
              ),
                    ],
                  ),
                ),
              ),
            );
          },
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
    // 选中文字/图标用加深红（浅红底上对比足够），
    // 未选中用深灰粗字，不再发灰看不清。
    final color = selected ? echoAccentDark : echoTextSecondary;
    final item = Material(
      color: selected
          ? echoAccentDark.withValues(alpha: 0.10)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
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
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w600,
                        color: color,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    // compact 时只有图标：tooltip + 语义标签补上文字说明。
    if (!compact) return item;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        onTap: onTap,
        child: ExcludeSemantics(child: item),
      ),
    );
  }
}
