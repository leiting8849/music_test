import 'lx_plugin_host.dart';
import 'lx_host_factory_stub.dart'
    if (dart.library.io) 'lx_host_factory_io.dart' as impl;

/// 创建 lx 宿主。
///
/// 桌面端默认拉起随应用打包的 Node 边车（lx + 三平台 API）；
/// 边车文件缺失或 Web 平台时回退 Mock 演示实现。
/// Web 平台没有 dart:io，条件导入保证能编译。
LxPluginHost createLxPluginHost({bool useSidecar = true}) =>
    impl.createLxPluginHost(useSidecar: useSidecar);
