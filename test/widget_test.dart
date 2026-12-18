import 'package:echo_music/app/app.dart';
import 'package:echo_music/app/providers.dart';
import 'package:echo_music/core/lx/mock_lx_plugin_host.dart';
import 'package:echo_music/data/mock_music_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// 分步推进假时钟并逐帧渲染。
///
/// 不用 pumpAndSettle：应用里有启动预载延迟（800ms）、加载转圈、
/// 路由/Hero 动画，pumpAndSettle 要么等不到帧就提前返回、把
/// 定时器留到测试结束报错，要么被转圈动画拖到超时。
/// 显式 pump 固定时长，既推进定时器又跑完动画，确定性更好。
Future<void> _pumpFor(WidgetTester tester, Duration total) async {
  const step = Duration(milliseconds: 100);
  var elapsed = Duration.zero;
  while (elapsed < total) {
    await tester.pump(step);
    elapsed += step;
  }
}

/// 用演示仓库 + Mock 边车宿主跑整壳：不依赖本机是否打包了边车，
/// 数据确定（12 个演示歌单、每单 1000 首），三平台均为未登录。
Widget _app() {
  return ProviderScope(
    overrides: [
      musicRepositoryProvider.overrideWithValue(MockMusicRepository()),
      lxPluginHostProvider.overrideWithValue(MockLxPluginHost()),
    ],
    child: const EchoApp(),
  );
}

void _useDesktopSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('外壳常驻：侧边栏 + 播放器，页面可切换', (tester) async {
    _useDesktopSize(tester);

    await tester.pumpWidget(_app());
    // 首帧 + 预载延迟 800ms + 预置完成，全部推进完再断言。
    await _pumpFor(tester, const Duration(milliseconds: 1500));

    // 发现页与常驻外壳
    expect(find.text('发现'), findsWidgets);
    expect(find.text('精选歌单'), findsOneWidget);
    expect(find.text('Echo'), findsOneWidget);
    expect(find.text('巅峰热歌'), findsWidgets);

    // 预载只预置不播放：播放器里有歌、处于暂停（播放图标），
    // 没有假播放的暂停图标。
    expect(find.text('未在播放'), findsNothing);
    expect(find.byIcon(Icons.play_circle_filled_rounded), findsOneWidget);
    expect(find.byIcon(Icons.pause_circle_filled_rounded), findsNothing);

    // 切到搜索页，外壳仍在
    await tester.tap(find.text('搜索').first);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Echo'), findsOneWidget);

    // 切到我的页，能看到三平台登录卡片与登录按钮
    await tester.tap(find.text('我的').first);
    await _pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.text('QQ音乐'), findsWidgets);
    expect(find.text('网易云音乐'), findsWidgets);
    expect(find.text('酷狗音乐'), findsWidgets);
    // 未登录状态下：QQ 是「登录获取 Key」，网易云/酷狗是「扫码登录」，
    // 且按钮可点（connected=false 不能锁死扫码入口）。
    expect(find.text('登录获取 Key'), findsOneWidget);
    expect(find.text('扫码登录'), findsNWidgets(2));
    expect(find.text('未登录'), findsNWidgets(3));
    final scanButton = tester.widget<FilledButton>(
      find
          .ancestor(
            of: find.text('扫码登录').first,
            matching: find.byType(FilledButton),
          )
          .first,
    );
    expect(scanButton.onPressed, isNotNull);

    // 切回发现，状态保活
    await tester.tap(find.text('发现').first);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text('精选歌单'), findsOneWidget);
  });

  testWidgets('点歌单卡片进入详情长列表', (tester) async {
    _useDesktopSize(tester);

    await tester.pumpWidget(_app());
    await _pumpFor(tester, const Duration(milliseconds: 1500));

    await tester.tap(find.text('巅峰热歌').first);
    // 路由转场 + 详情 FutureBuilder 加载，推进足够时长。
    await _pumpFor(tester, const Duration(milliseconds: 1000));
    expect(find.text('播放全部'), findsOneWidget);
    expect(find.textContaining('1000 首'), findsWidgets);
    // 外壳仍常驻（侧边栏 + 播放器不随详情页销毁）。
    expect(find.text('Echo'), findsOneWidget);
  });
}
