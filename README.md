# Echo 回声音乐 · Flutter 版 v0.2

从头重开的音乐软件最小骨架，目标只有一个：**先验证界面切换丝滑流畅**。
iOS 风格浅色 UI，QQ音乐 / 网易云音乐 / 酷狗音乐三平台统一数据模型，
播放与下载由 **lx 自定义音源脚本**解析直链（Node.js 边车进程托管）。

当前是演示数据 + 模拟播放（无真实音频），但架构接口都是真实形态，
接入真实平台数据、真实播放器、真实 lx 脚本时不用改界面层。

## 快速开始（Windows）

前置：安装 [Flutter stable](https://docs.flutter.dev/get-started/install/windows)，
并开启 Windows 桌面支持（`flutter config --enable-windows-desktop`），
需要 Visual Studio 2022 的「使用 C++ 的桌面开发」工作负载。

```powershell
# 1. 解压源码后进入目录
cd echo-flutter

# 2. 生成平台工程文件（windows / web）
#    本骨架包只含 lib/、test/、sidecar/ 与 pubspec，
#    平台目录由 flutter create 生成，不会覆盖已有代码
flutter create --platforms=windows,web --project-name echo_music --org com.echo .

# 3. 拉依赖
flutter pub get

# 4. 运行（Windows 桌面）
flutter run -d windows

# 5. 发布构建
flutter build windows --release
# 产物在 build\windows\x64\runner\Release\
```

也可以先用 Web 快速看效果：`flutter run -d chrome`
（Web 下 lx 边车不可用，自动走 Mock，属预期行为）。

跑测试与静态检查：

```powershell
flutter analyze
flutter test
```

单独验证 lx 边车（需要本机有 Node ≥ 18）：

```powershell
cd sidecar
echo {"jsonrpc":"2.0","id":1,"method":"ping","params":{}} | node src/host.js
# 应返回 {"jsonrpc":"2.0","id":1,"result":{"ok":true,...}}
```

## 项目结构

```
echo-flutter/
├── lib/
│   ├── main.dart                  # 入口：ProviderScope + EchoApp
│   ├── app/
│   │   ├── app.dart               # MaterialApp.router
│   │   ├── router.dart            # go_router 路由（StatefulShellRoute 保活）
│   │   ├── shell.dart             # 常驻侧边栏 + 内容区 + 悬浮播放器
│   │   ├── theme.dart             # iOS 风格浅色主题
│   │   └── providers.dart         # Riverpod 依赖注入（换实现只改这里）
│   ├── domain/
│   │   ├── models.dart            # 统一 Song / Playlist / PlatformSource
│   │   └── music_repository.dart  # 数据层抽象接口
│   ├── data/
│   │   └── mock_music_repository.dart  # 演示数据（每歌单 1000 首）
│   ├── core/
│   │   ├── playback/              # PlaybackEngine 接口 + Mock 实现
│   │   ├── lx/                    # LxPluginHost 接口 + Mock + 边车客户端
│   │   └── download/              # DownloadManager 接口 + Mock 实现
│   └── features/
│       ├── discover/              # 发现：平台筛选 + 卡片横滑 + 网格
│       ├── playlist/              # 歌单详情：Hero 封面 + 1000 首长列表
│       ├── search/                # 搜索：防抖 + 平台筛选
│       ├── player/                # 底部播放器 + 全屏播放页（歌词高亮）
│       ├── profile/               # 我的：lx 状态 + 下载列表
│       └── widgets/               # 封面、来源徽标、歌曲行
├── sidecar/                       # Node.js lx 脚本宿主（边车）
│   ├── package.json
│   ├── src/host.js                # JSON-RPC 宿主入口
│   ├── src/lx-api.js              # lx API 注入（on/request/utils…）
│   └── examples/demo-script.js    # 演示 lx 脚本
└── test/                          # 模型/仓库/播放/lx/下载/界面测试
```

## 丝滑设计决策

1. **外壳常驻**：侧边栏和底部悬浮播放器是外壳的一部分，永不销毁；
   页面切换只换中间内容区。
2. **页面保活**：`StatefulShellRoute.indexedStack`，切走再回来，
   滚动位置、筛选条件、搜索词都保留，不重新加载。
3. **播放器状态隔离**：低频状态（切歌/播放暂停）走 Riverpod，
   UI 用 `select` 只订阅需要的字段；高频进度是独立的
   `ValueListenable<Duration>`，只有进度条/时间/歌词高亮订阅，
   tick 时只重绘那一小块，不重建整个界面。
4. **长列表虚拟化**：歌单详情 1000 首用 `SliverFixedExtentList.builder`
   固定行高，只构建可见行；搜索结果同样固定行高。
5. **共享元素转场**：歌单卡片封面 → 详情页封面、底部播放器封面 →
   全屏播放页封面，都是 Hero 动画。
6. **封面零网络**：演示封面是本地渐变色块，无图片解码开销；
   接入真实封面时用缓存图片组件并提前缩放，接口不变。
7. **动画克制**：只动 transform / opacity 类属性，
   不用全屏模糊（BackdropFilter），阴影轻量。
8. **搜索防抖**：输入停顿 300ms 才触发搜索，避免逐字打接口。

## lx 边车架构（播放与下载的核心）

lx 自定义音源脚本是**必需功能**：播放和下载的直链都由它解析。
链路是：

```
播放：LxPluginHost.resolvePlayUrl(song)   → 直链 → PlaybackEngine 播放流
下载：LxPluginHost.resolveDownloadUrl(song) → 直链 → Dart 侧流式下载到本地
```

### 为什么用 Node 边车，不在 Flutter 里嵌 JS 引擎（QuickJS 等）

- **兼容性**：lx 脚本生态是按 Node 环境写的，普遍用到 Buffer、crypto、
  HTTP 请求等能力。嵌 JS 引擎要自己逐个补齐这些 API，
  脚本能不能跑全靠运气；Node 边车是脚本的原生环境。
- **隔离性**：脚本崩溃、死循环、内存泄漏只拖垮边车进程，
  Flutter UI 不受影响；健康检查失败后自动重启边车，用户无感知。
- **复用**：Electron 版验证过的脚本逻辑与 API 面可以平移。

### 通信协议：stdio JSON-RPC

Flutter 与边车之间用 **stdio 上的换行分隔 JSON-RPC 2.0**，
不用本地回环 HTTP：不占端口、不会触发防火墙弹窗、
边车生命周期与主进程天然绑定（主进程退出，stdin 关闭，边车自动退出）。
日志走 stderr，stdout 只走协议。

| 方法 | 说明 |
| --- | --- |
| `ping` / `health` | 健康检查，返回脚本数 |
| `lx.importScript` | 导入脚本（`url` / `filePath` / `code` 三选一） |
| `lx.validateScript` | 校验脚本（语法 + 是否注册 request 处理器） |
| `lx.listScripts` | 列出已导入脚本 |
| `lx.resolvePlayUrl` | 解析播放直链 `{song, quality}` |
| `lx.resolveDownloadUrl` | 解析下载直链 `{song, quality}` |
| `shutdown` | 优雅退出 |

Dart 侧接口在 `lib/core/lx/lx_plugin_host.dart`，
真实客户端 `sidecar_lx_plugin_host.dart` 负责拉起进程、收发 JSON-RPC、
进程退出时让所有等待中的请求失败（上层可触发重启）。
骨架默认注入 Mock 实现（`providers.dart` 里 `createLxPluginHost()`），
接入边车时改成 `createLxPluginHost(useSidecar: true)`。

### 打包时如何捆绑 Node 运行时

发布包目录形态（Windows）：

```
Echo/
├── echo_music.exe
├── sidecar/
│   ├── node.exe          # 捆绑的 Node 运行时（官方二进制，约 70MB）
│   ├── package.json
│   └── src/host.js       # 本仓库 sidecar/src/
└── data/                 # Flutter 资源
```

- 构建后把 `sidecar/` 整个目录（含 `node.exe`）拷进 Release 目录；
  可用 Inno Setup / MSIX 打包时一并带上。
- `lx_host_factory_io.dart` 按「可执行文件同目录 `sidecar/node.exe`」
  定位运行时，开发期可用环境变量 `ECHO_NODE`、`ECHO_LX_HOST` 覆盖。
- 用户**不需要**自己装 Node，也不需要跑任何命令：
  应用启动（或首次播放/下载）时自动拉起边车，
  「我的」页能看到 lx 服务状态和手动重启入口。
- Node 运行时体积是主要代价；如需瘦身，可评估
  Node SEA（单文件可执行）或裁剪版运行时，但兼容性优先。

### 脚本沙箱说明

边车用 Node `vm` 模块在沙箱中执行脚本，注入 `lx` API
（`lx.on('request', handler)`、`lx.request`、`lx.utils` 等基础子集）。
骨架阶段不放行 `require`；接入真实脚本生态时，
按白名单（crypto / http / https / zlib 等）逐步开放，
并补齐 lx-music 桌面版的 utils API 面。

## 下载管理

`DownloadManager` 接口（`lib/core/download/`）：
`enqueue / pause / resume / cancel` + 任务列表 listenable，
任务含歌曲、音质、保存路径、进度、状态。
真实实现流程：lx 解析下载直链 → Dart 侧用 HttpClient/dio
流式写文件（支持 Range 断点续传）→ 汇报进度。
骨架的 Mock 实现模拟这一全过程，「我的」页可看进度、暂停/继续。

## 三平台 API 与简化登录（v0.2）

三平台数据调用全部在 Node 边车里（`platform.*` JSON-RPC 方法），
Flutter 只拿统一的 Song / Playlist；边车不可用或平台未登录时
自动回退演示数据并在「我的」页明示状态，绝不白屏。

| 平台 | 通道 | 能力 |
| --- | --- | --- |
| QQ音乐 | 官方 Agent Gateway（a.y.qq.com） | 搜索 / AI 歌单 / 每日推荐 / 歌单详情 / 排行榜 |
| 网易云音乐 | 官方 @music163/ncm-cli（随应用打包） | 搜索 / 我的歌单 / 歌单详情（无官方排行榜命令） |
| 酷狗音乐 | 本地托管 MakcRe/KuGouMusicApi（MIT，非官方，CI 打包时填充） | 搜索 / 歌单广场 / 我的歌单 / 排行榜 |

### 登录流程（每家一个按钮）

- **酷狗**：「我的」→ 酷狗卡片「扫码登录」→ 手机扫一下 → 自动保存、自动刷新。共 2 步。
- **网易云**：已保存凭证时同上扫码 2 步；首次需 appId/privateKey
  （开放平台已审核开发者）：点「扫码登录」会打开官方控制台，
  在折叠区粘贴凭证保存后自动进入扫码。
- **QQ音乐**：「登录获取 Key」→ 官方页面登录后点复制 Key →
  应用自动从剪贴板识别保存。手动粘贴是折叠兜底。

用户全程不跑命令、不装东西、不接触 cookie。

### 凭证存储

凭证只存边车侧本机数据目录（Windows：`%APPDATA%\EchoMusic`，
可用 `ECHO_DATA_DIR` 覆盖），文件权限收紧（0600，Windows 依赖
用户目录 ACL）；不进仓库、不回显、不写日志。退出登录即删除对应凭证。

### 打包

GitHub Actions 构建时自动：生成 Windows 平台工程、构建 Release、
把 `sidecar/`（含 npm 安装的 ncm-cli 依赖、克隆填充的酷狗组件）
与 Node 运行时一起放进便携包的 `sidecar/` 目录。解压双击
`echo_music.exe` 即用。

## 已知限制

- 播放仍是模拟引擎（无真实音频），lx 解析链路已接通边车；
  下一步用 media_kit 实现真实播放、下载落盘。
- lx 脚本可在「我的」页粘贴链接/代码导入，导入后持久化、重启自动恢复；
  脚本与应用同权限运行（Node vm 不是安全边界），只导入可信脚本。
- 未登录/未配置时页面显示演示数据横幅明示，不会把演示数据冒充真实数据。
- 凭证为本地明文 JSON（目录权限收紧）；DPAPI 加密与脚本/凭证进程隔离
  是后续安全加固项。
- 网易云无官方排行榜；QQ 歌曲字段以官方回包为准（部分无专辑/时长）。
- 歌词是占位行高亮，未接真实歌词数据。
- 平台工程目录（windows/）由 CI 或本地 `flutter create` 生成。
