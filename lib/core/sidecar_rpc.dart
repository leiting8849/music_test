/// Node 边车 JSON-RPC 通道抽象。
///
/// lx 脚本（lx.*）与三平台 API（platform.*）共用同一个边车进程、
/// 同一条 stdio 通道；真实实现是 SidecarLxPluginHost，
/// Mock/Web 环境下调用直接抛错，上层回退演示数据。
abstract interface class SidecarRpc {
  Future<Map<String, dynamic>> callRpc(
    String method, [
    Map<String, dynamic> params = const {},
    Duration timeout = const Duration(seconds: 45),
  ]);
}
