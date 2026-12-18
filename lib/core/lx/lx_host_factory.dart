import 'lx_plugin_host.dart';
import 'lx_host_factory_stub.dart'
    if (dart.library.io) 'lx_host_factory_io.dart' as impl;

/// 创建 lx 宿主。
///
/// 默认返回 Mock（骨架演示、Web 验证时可用）；
/// 桌面端传 useSidecar: true 时拉起 Node 边车。
/// Web 平台没有 dart:io，条件导入保证能编译。
LxPluginHost createLxPluginHost({bool useSidecar = false}) =>
    impl.createLxPluginHost(useSidecar: useSidecar);
