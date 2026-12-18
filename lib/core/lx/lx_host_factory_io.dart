import 'dart:io';

import 'lx_plugin_host.dart';
import 'mock_lx_plugin_host.dart';
import 'sidecar_lx_plugin_host.dart';

LxPluginHost createLxPluginHost({bool useSidecar = true}) {
  if (!useSidecar) return MockLxPluginHost();
  // 打包后 sidecar/ 与可执行文件同目录；开发期可用环境变量覆盖。
  final exeDir = File(Platform.resolvedExecutable).parent.path;
  final node = Platform.environment['ECHO_NODE'] ??
      '$exeDir${Platform.pathSeparator}sidecar'
          '${Platform.pathSeparator}node${Platform.isWindows ? '.exe' : ''}';
  final host = Platform.environment['ECHO_LX_HOST'] ??
      '$exeDir${Platform.pathSeparator}sidecar'
          '${Platform.pathSeparator}src'
          '${Platform.pathSeparator}host.js';
  // 边车文件不在（开发期未打包/Web 预览）时回退演示实现，绝不白屏。
  if (!File(host).existsSync()) return MockLxPluginHost();
  return SidecarLxPluginHost(nodeExecutable: node, hostScriptPath: host);
}
