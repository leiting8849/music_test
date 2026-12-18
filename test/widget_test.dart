import 'package:echo_music/app/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('外壳常驻：侧边栏 + 播放器，页面可切换', (tester) async {
    // 桌面尺寸
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const ProviderScope(child: EchoApp()));
    await tester.pumpAndSettle();

    // 发现页与常驻外壳
    expect(find.text('发现'), findsWidgets);
    expect(find.text('精选歌单'), findsOneWidget);
    expect(find.text('Echo'), findsOneWidget);

    // 切到搜索页，外壳仍在
    await tester.tap(find.text('搜索').first);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Echo'), findsOneWidget);

    // 切到我的页，能看到 lx 服务状态
    await tester.tap(find.text('我的').first);
    await tester.pumpAndSettle();
    expect(find.text('lx 音源服务'), findsOneWidget);

    // 切回发现，状态保活
    await tester.tap(find.text('发现').first);
    await tester.pumpAndSettle();
    expect(find.text('精选歌单'), findsOneWidget);
  });

  testWidgets('点歌单卡片进入详情长列表', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const ProviderScope(child: EchoApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('巅峰热歌').first);
    await tester.pumpAndSettle();
    expect(find.text('播放全部'), findsOneWidget);
    expect(find.textContaining('1000 首'), findsWidgets);
  });
}
