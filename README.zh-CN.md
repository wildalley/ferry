# 渡 Ferry

[English](README.md) | 简体中文

一个基于 Flutter 的 sing-box 客户端，支持 **Android**、**Linux** 和 **Windows**，前身是 **SingBox Client**。界面采用雾面工业单色与信号橙主色、全幅交互式 3D 点阵航线地球和纸飞机标志，提供亮色与暗色主题，以及中英文界面。设计说明见 [docs/design/README.md](docs/design/README.md)，版本变化见 [CHANGELOG.md](CHANGELOG.md)。

三个平台都能真正跑代理，只是方式不同：

- **Android** 内嵌内核：Kotlin 写的 `VpnService` 通过自行编译的 `libbox.aar` 驱动 sing-box。
- **Linux** 通过 Clash API 托管安装包内置或系统提供的 `sing-box` 进程。`libbox.aar` 只能用于 Android，桌面 TUN 由内核进程创建。
- **Windows** 用同样的方式托管随安装包附带的 `sing-box.exe`。系统代理模式通过 WinINet 暴露本地的 mixed 代理；TUN 模式使用 sing-box 内置的 Wintun 支持，并通过 UAC 提权。

## 当前版本

**v0.5.3** 升级内置补丁内核至 **1.14.4-ferry.3**（改用 Go 1.27.5 构建并修复 `chi/v5`、`x/net`、`pkg/sftp` 安全公告），将应用升级至 Flutter 3.50.3 与 `material_ui`，并将桌面端托盘与窗口管理（`tray_manager` 0.9.2 / `window_manager` 0.7.2）迁移至 `nativeapi` 原生接口（Linux 托盘改走 D-Bus `StatusNotifierItem`，移除 `libayatana-appindicator` 依赖），同时升级 Android Gradle 与 Kotlin 构建链。详见 [更新日志](CHANGELOG.md#053--2026-12-15)。

## 功能

**代理运行时（Android）**

- 前台 `VpnService` 管理 VPN 生命周期，带通知栏和停止按钮
- 通过 `CommandServer` / `CommandClient` 驱动 sing-box 1.14.4
- 界面实时显示状态、流量计数，以及有上限、可清空的日志
- 通过 `selector` 出站在运行中切换节点，不需要重启隧道
- `urltest` 组可作为一个出口选项，由内核自己挑选最快的节点
- Flutter 引擎被杀掉后隧道依然在运行；重新打开应用会重新连上正在运行的服务
- 分流规则集打包在 APK 里，启动时不需要联网；过期的规则集会在隧道建立后自动更新

**代理运行时（Windows）**

- 托管一个随程序附带、校验和固定的 `sing-box.exe`
- 通过 Clash API 控制内核：切换节点、逐个节点测速、流量、连接数和内存
- 两种模式。默认是系统代理，不需要任何权限，会自动把 WinINet 指向本地入站；TUN 接管全部流量，会通过 UAC 弹窗请求管理员权限，可选的「系统 HTTP 代理」设置还能同时把本地入站暴露给 WinINet 应用。固定版本的 sing-box 自带 Wintun 支持，不需要另外放一份 `wintun.dll`
- 在断开、退出，以及异常退出后的下一次启动时，恢复用户原来的 WinINet 代理设置
- 用 Job Object 托管进程：界面意外关闭时，内核进程会被一并回收
- 进程输出、Clash API 流量、选择器变化和测速结果，与 Android 进入同一套有上限的界面数据流

**代理运行时（Linux）**

- 托管内置或系统提供的 `sing-box`（≥ 1.12），通过 Clash API 切换节点、逐个测速并读取流量、连接数和内存
- 两种模式。默认是系统代理，完全不需要权限，会把 GNOME 或 KDE 指向本地入站；TUN 接管全部流量，缺少权限时通过 polkit 为内核申请文件 capability，弹窗依赖桌面认证代理
- 在断开、退出，以及异常退出后的下一次启动时，恢复桌面原来的代理设置
- 内核的标准输出和错误输出会进入日志页，启动失败时能看到原因
- 找不到内核、内核版本太旧、内核拒绝创建 TUN，都会用用户的语言说明原因和解决办法

**桌面外壳**

Linux 和 Windows 共用。

- 托盘图标反映连接状态，菜单里有显示/隐藏窗口、连接/断开，以及可勾选的代理模式
- 托盘菜单的「显示窗口 / 隐藏窗口」会跟随窗口的真实状态，无论窗口是通过托盘、任务栏、最小化、窗口管理器快捷键还是再次启动被显示或隐藏的
- 关闭窗口只是隐藏，隧道继续运行；如果托盘图标没能装上，关闭按钮会改为直接退出，避免窗口藏到一个无法唤回它的图标后面
- 隐藏或最小化时暂停绘制、动画和首页时钟；恢复窗口后保留所在页面和滚动位置。代理流量和统计数据在后台继续
- 退出时先停止内核并恢复桌面代理设置，再结束进程，不会让系统指向一个已经没有服务的端口
- 再次启动应用时，会把已在运行的那个窗口调到前台，而不是再起一个绑不上端口的进程

**导入**

- 订阅链接，包括 `subscription-userinfo` 中的流量配额和到期时间，并在首次导入时即可选择客户端 `User-Agent` 预设（`sing-box`、`FlClash`、`clash.meta`、`mihomo`、`clash-verge`、`v2rayN`）或自定义标识
- Clash / mihomo YAML（`proxies:`），可粘贴、从订阅拉取或读取文件：vless（reality、flow、uTLS）、vmess、trojan、shadowsocks（obfs、v2ray-plugin）、hysteria2、tuic v5、anytls、socks5 和 http，支持 ws/httpupgrade/grpc/h2/http 传输。节点 ID 与分享链接一致，同一节点无论以哪种格式导入都会保留延迟和收藏
- 二维码：Android 用摄像头扫描，所有平台都可以从图片识别（桌面上通常是截图）。识别结果会填进导入框，确认后才会导入
- 分享链接：vless、vmess、trojan、shadowsocks、hysteria2、tuic、anytls、socks、http，支持 reality、uTLS，以及 ws/grpc/h2/httpupgrade 传输。内核会拒绝的 `fp=` 指纹（有些面板会输出 `unsafe` 这类无效值，导致 sing-box 1.14 拒绝整个配置）会在导入时和生成配置时被丢弃，一个坏节点不会让整个连接起不来
- sing-box JSON 配置，完整文件或单独的 `outbounds` 数组
- 从磁盘读取配置文件

节点 ID 由服务器身份推导，重新导入订阅时会保留已测得的延迟和收藏状态。

**界面**

- 首页、节点、规则、日志、设置五个页面；全幅交互式 **3D 点阵航线地球**常驻背景，桌面端采用底部悬浮胶囊导航与右侧圆角磨砂抽屉（支持 `ESC` 关闭），手机端采用紧凑底栏与底部圆角抽屉
- 开放式首页 HUD 悬浮在地球之上，每项信息只出现一次：连接状态、当前出口节点、扁平胶囊连接开关、内联 `规则 / 全局 / 直连` 切换、实时上下行速率与曲线，以及出口 IP
- 亮色（原始铝灰）和暗色（哑光碳黑）主题配信号橙强调色，可跟随系统，也可手动指定
- 中文和英文，可跟随系统语言，也可手动指定
- 隧道建立后，延迟通过隧道测量（内核对每个代理做 URL 测试）；未连接时，对 TCP 节点做有超时上限的 TCP 握手测量；UDP/QUIC 节点等隧道启动后再测，避免被误判为不可达
- 节点按来源分组，可折叠、搜索、按延迟排序，并按需构建，几百个节点的订阅也能瞬间打开；每个节点使用代码绘制的**圆形矢量国旗**（在 Windows、Linux 与 Android 上显示一致），悬停节点或策略组时会在 3D 地球上实时预览航线
- 单节点链式代理：让一个节点经由另一个节点出去，支持多跳、3D 航线分段展示与防环
- 事件驱动动效：随隧道连接与流量状态响应，空闲或开启「减少动态效果」时保持静止
- 出口 IP 读数，经由隧道获取。这是唯一能确认流量确实从节点出去、而不是从用户自己线路出去的检查
- 订阅过期时，连接时会自动刷新
- 可查看生成的配置，便于排查问题
- **可选的检查更新**：每天在后台静默向 GitHub 查询一次最新发布；有新版本时，首页会出现一张可关闭的提示卡片，设置 → 关于里也会显示。它不会下载或安装任何东西，也不会单独更新 sing-box 内核——内核随每个版本一起发布，与该版本生成的配置格式相匹配

**分流规则**

- 内置规则集处理常见情况：国内直连、拦截广告、其余走代理
- 自定义规则处理具体情况，每条规则一个匹配条件、一个去向。可匹配域名、域名及其子域名、域名关键字、IP/CIDR、端口或进程名；去向可选代理、直连或拦截
- 按页面上显示的顺序匹配，并且排在内置规则集之前，所以你为某个域名写的规则优先于包含数百万条目的列表
- 可调整顺序，可单独停用而不删除，并且在交给内核前就会校验——端口写错会直接在界面上提示，而不是变成一个起不来的隧道
- 修改规则会重新加载正在运行的隧道，规则立即生效
- **策略组**：带名字的出口，每个组可以单独选一个节点（或「自动」）。比如让「AI」走美国节点、「流媒体」走香港节点，其余流量仍走主节点。规则除了代理/直连/拦截，还可以指向某个策略组。每个组都可以在连接中实时切换节点，不影响主节点，也不会断开连接。删除策略组时，指向它的规则会自动改走主节点；组里选的节点不见了会回退到「自动」，因此过期的引用永远不会让内核起不来
- 策略组还可以挂**规则集**：geosite 分类（`openai`、`netflix`）、geoip 国家（`geoip:jp`）或任意 `.srs` 文件链接。规则集由应用下载并以本地文件引用，未下载成功的不会写进配置，也就不会让内核起不来

## 环境要求

```text
Flutter 3.50+
Dart 3.14+
```

构建 Android：需要 JDK 17、带 NDK 的 Android SDK，以及用于编译 `libbox.aar` 的 Go。CI 固定 Go 1.27.5 和 NDK 28.2.13676358。

构建 Linux：除了 Flutter 常规的桌面工具链（clang、cmake、ninja、GTK3），还需要 X11/Xi 和 libsecret 开发包：

```bash
sudo apt-get install libx11-dev libxi-dev libsecret-1-dev   # Debian、Ubuntu
sudo pacman -S --needed libx11 libxi libsecret             # Arch
```

运行时需要已解锁的 Secret Service，例如 GNOME Keyring 或兼容的 KWallet 服务。不可用时程序会保留数据并提供重试，不会退回明文存储。Android 上若 Keystore 在首次使用时就失败（尚未保存过数据），该安装改用应用私有且排除备份的存储，因为用户无法修复设备厂商的 Keystore 故障。

## 构建

`android/app/libs/libbox.aar` 不在仓库里，需要从 sing-box 源码编译，当前 arm64 构建实测约 13.5 MiB。先编译它：

```bash
./scripts/build-libbox.sh
```

脚本把 sing-box 和它的 gomobile 分支固定到具体提交，把 aar 写到 `android/app/libs/`。节点模型不支持 Tailscale，因此默认关闭；可用 `WITH_TAILSCALE=1` 还原对照构建。需要设置 `ANDROID_HOME` 和 `ANDROID_NDK_HOME`，或者把 SDK 放在脚本能找到的标准位置。

然后：

```bash
flutter pub get
flutter build apk --release --target-platform android-arm64
```

`--target-platform android-arm64` 很重要：aar 只编了 arm64，如果打通用 APK，其他架构里不会有 `libbox.so`，一启动就会崩溃。

桌面端不需要 aar：

```bash
flutter run -d linux
flutter run -d windows
```

在 Windows 上，导入订阅后点「连接」即可。默认是系统代理模式，会自动配置 WinINet。如果要透明接管 TCP/UDP，到「设置 → 代理模式 → TUN」；可选的「系统 HTTP 代理」还会为不走虚拟网卡的应用配置 WinINet。第一次启动 TUN 时 Windows 会弹出 UAC 提权，提权后的新实例会自动继续刚才的连接。

### 打包

`scripts/package.sh` 构建 Linux 和 Android 安装包，输出到 `dist/`：

```bash
scripts/package.sh            # 当前机器能构建的全部
scripts/package.sh deb apk    # 或指定其中几个
```

| 产物 | 需要 |
| --- | --- |
| `ferry_<版本>-<构建号>_amd64.deb` | 上面的 Linux 工具链即可——有 `dpkg-deb` 时用它，否则用 `ar` + `tar` |
| `ferry-<版本>-<构建号>-x86_64.pkg.tar.zst` | `makepkg` 和 `fakeroot`，也就是需要 Arch 系统 |
| `ferry-<版本>-<构建号>-arm64.apk` | JDK、Android SDK，以及 `android/app/libs/libbox.aar` |
| `ferry-windows-x64-<版本>-<构建号>-setup.exe` | Windows、Visual Studio C++ 工具链、Inno Setup 6，以及用 Go 1.27.5 编译的补丁内核 |
| `ferry-windows-x64-<版本>-<构建号>.zip` | 与 EXE 安装版从同一份 Windows 程序目录生成 |

Windows 上先构建内核并运行 `flutter build windows --release`，再运行
`pwsh -File scripts/package-windows.ps1`，同时生成 ZIP 和 EXE。ZIP 解压后运行
`ferry.exe`，保留旁边的 DLL 和 data 目录。安装版包含 Flutter 程序、sing-box
和应用目录内的 Visual C++ 运行库，默认安装到当前用户的
`%LOCALAPPDATA%\Programs\Ferry`，创建开始菜单入口，可选桌面快捷方式，支持覆盖升级；
卸载保留设置和凭据。升级或卸载前，请从托盘菜单退出 Ferry。
CI 会在 Windows runner 上检查 ZIP 解压后的文件摘要、静默安装、快捷方式、卸载注册、修复安装和卸载。

缺少工具的产物会被跳过并打印原因，其余照常构建。所有图标——启动图标、托盘图标、Windows 图标，以及 `docs/design/icon/linux/` 里 Linux 桌面用的各尺寸图标——都由应用绘制标志的同一段代码生成：

```bash
RENDER_ICONS=1 flutter test test/render_icons_test.dart
```

两种 Linux 安装包的文件布局相同：程序放在 `/usr/lib/ferry/`，通过 `/usr/bin/ferry` 软链接启动，另带桌面启动项和各尺寸 hicolor 图标。构建都不需要 root——deb 可以退回用 `ar`+`tar`，`makepkg` 本来就拒绝以 root 运行。两者都把 X11/Xi 和 libsecret 运行库列为硬依赖，因为程序链接了它们，缺了就加载不起来。两者也都声明替代旧的 `singbox-client` 包，升级时会把旧包换掉，而不是新旧并存。

## 持续集成

`.github/workflows/build.yml` 包含六个任务：

| 任务 | 运行环境 | 产出 |
| --- | --- | --- |
| `verify` | `ubuntu-24.04` | 静态分析、Flutter/Python 测试、锁定 Dart 依赖扫描 |
| `linux-core` | `ubuntu-24.04` | 构建和扫描两个 Linux 安装包共用的补丁内核 |
| `package` | `ubuntu-24.04` | deb 和 arm64 APK |
| `windows` | `windows-latest` | Windows x64 ZIP 和 EXE 安装版，含 ZIP、安装、修复和卸载检查 |
| `arch` | `archlinux:base-devel` 容器 | `.pkg.tar.zst` |
| `release` | `ubuntu-24.04` | 推送 `v*` tag 且四个前置任务全部成功后发布 GitHub Release |

Ubuntu 任务配置 JDK 17，并使用 runner 的 Android SDK 安装固定版本 NDK。AAR 缓存键包含源码提交、工具链版本和构建脚本。两个 Linux 任务都会安装各自发行版的 X11/Xi 和 libsecret 开发包。Flutter 下载和 Gradle wrapper 均校验摘要。

Arch 包单独一个任务，因为写 `.PKGINFO`、`.MTREE` 和 `.BUILDINFO` 的 `makepkg` 只存在于 Arch 上；而且在 Arch 上打的 deb 会链接比 Debian 更新的 glibc。容器里的一切都以普通用户运行：`makepkg` 和 `flutter` 都拒绝以 root 运行。

构建成功的任务各自上传产物；正式发布要求全部前置任务通过，包括依赖扫描与 APK 校验。Go 告警及扫描失败在普通分支和版本 tag 上均阻断构建。Release 下载区只保留 APK、deb、Arch 包、Windows ZIP、Windows EXE 安装版和 `SHA256SUMS`；构建来源证明通过 GitHub attestations 记录。依赖清单、内核来源与构建记录、安装测试日志以及 Android/Linux 的 Dart 调试符号分别保留在 CI artifacts 中，扫描失败也保留已生成的报告。

**签名**：只有版本 tag 从受保护的 `release` environment 还原 4 个 secret：`FERRY_KEYSTORE_BASE64`（`.jks` 文件的 base64）、`FERRY_KEYSTORE_PASSWORD`、`FERRY_KEY_ALIAS` 和 `FERRY_KEY_PASSWORD`。维护者须配置该环境的 refs 限制和审批，并将这些 secret 移出仓库级作用域。其他 CI 构建使用 debug 密钥；tag 缺少签名配置或证书与固定的正式签名不匹配时会失败。本地构建时，把同样的 4 个值以 `storeFile`、`storePassword`、`keyAlias`、`keyPassword` 写进 `android/key.properties`（已被 git 忽略）。请务必备份密钥库：用其他密钥签名的版本无法升级已安装的应用。

## 验证

```bash
flutter analyze
flutter test
```

截至 2026-11-10，719 个测试通过、19 个跳过，覆盖：分享链接解析（包括 uTLS 指纹白名单）、配置生成、链式代理与防环、重复出站标签处理、自定义规则校验与位置、策略组的配置生成、实时切换与规则集、Clash YAML 导入（开发时用 `sing-box check` 校验过输出）、二维码识别、节点列表按需构建、检查更新、从 SingBox Client 迁移桌面数据、导入格式识别、两个桌面运行时共用的 Clash API 客户端、polkit 授权、基于模拟对象的 Linux 系统代理后端、退出流程、单实例 socket、托盘菜单构建、后台暂停动画与日志跟随回调上限、基于模拟控制器的界面交互，以及包含配色对比度在内的本地化与主题检查。Windows 的提权判断有单元测试；它的 WinINet 桥接、Job Object 和真实 TUN 网卡仍需要在 Windows 上验证。

视觉回归截图需要设置环境变量才会运行，因为它们依赖本机字体渲染，只在录制它们的机器上有意义：

```bash
VISUAL_SNAPSHOTS=1 flutter test test/visual_snapshot_test.dart
```

端到端的隧道行为——真实节点承载真实流量——没有自动化验证，需要真实订阅才能测试。依赖内核运行时上报数据的部分同样如此，包括延迟排序背后的 URL 测试结果。

托盘菜单、首次启动时的 polkit/UAC 弹窗、窗口隐藏/显示循环的自动化测试使用模拟对象，覆盖菜单内容、退出顺序、`pkexec` 参数和 socket 交接。它们仍需要在更多桌面环境和 Windows 安装上做实际验证。

`0.1.5-12` 的 Linux 版本包含了后台呈现方面的修复，起因是长时间驻留托盘后客户端内存约 1.2 GiB 的报告。该包安装后，重启并确认加载的是新的应用库；长时间运行的内存稳定性仍未验证。详见[内存问题调查与验证记录](docs/memory-investigation-2026-10.md)。

## 从 SingBox Client 升级

应用在 0.3.0 改名，标识也随之改变：Dart 包和可执行文件叫 `ferry`，Linux 安装包叫 `ferry`（安装在 `/usr/lib/ferry`），应用 ID 为 `com.wildalley.ferry`。

- **Linux 和 Windows** 会保留你的数据。新版第一次启动时，会从旧位置复制设置（订阅、节点、设置、规则）、规则集和内核缓存——Linux 上是 `~/.local/share/com.wildalley.singbox_client/` 和 `~/.local/share/singbox-client/`，Windows 上是 `%APPDATA%\com.wildalley\SingBox Client` 和 `%LOCALAPPDATA%\SingBox Client`。旧数据原样保留。请先退出旧版再启动新版：两者的单实例锁放在不同位置。
- **Android** 上，由于应用 ID 变了，系统会把它当作一个全新的应用：旧版无法升级上来，数据也读不到。请安装 0.3.0，重新导入订阅，然后卸载旧的 SingBox Client。

## 本地化

文案位于 `lib/l10n/app_en.arb` 和 `app_zh.arb`。修改后运行：

```bash
flutter gen-l10n
```

`AppState` 从不拼接面向用户的句子；它只上报一个 `NoticeKind`，由界面翻译，这样业务逻辑不依赖 `BuildContext`。

## 平台状态

| 平台 | 代理运行时 | 界面 |
| --- | --- | --- |
| Android（arm64） | 通过 libbox + VpnService 运行 sing-box | 有 |
| Linux（x86_64） | 托管 `sing-box` 进程 + Clash API | 有 |
| Windows（x64） | 托管 `sing-box.exe` + WinINet 系统代理，或提权后的 Wintun TUN | 有 |

两个桌面运行时是同一个基于 Clash API 的进程托管适配器，见 [`docs/architecture.md`](docs/architecture.md)；区别在于系统代理的设置方式——Linux 用 `gsettings`/`kwriteconfig`，Windows 用 WinINet——以及提权流程。Linux 给系统安装的内核授予文件权限；Windows 在选择 TUN 时通过 UAC 重新启动应用。

官方 Linux 包内置内核。本地构建未内置内核时，需要 `PATH` 上有 1.12 或更新的 `sing-box`。可以用 `SINGBOX_BINARY` 指定其他路径。两种模式如下：

| 模式 | 权限 | 能接管的流量 |
| --- | --- | --- |
| 系统代理 | 不需要 | 遵守桌面代理设置的应用；仅 TCP |
| TUN | `CAP_NET_ADMIN` | 全部流量，包括 UDP |

**默认是系统代理**，连接不需要提权。首次开启 TUN 会先检查实际内核文件的
`cap_net_admin`、`cap_net_raw`。已有权限直接连接；缺少权限时，通过系统 `pkexec` 和
`setcap` 请求授权。能否显示密码框取决于桌面认证代理和 polkit 策略，不能保证每次都弹窗。

应用校验工具和目标的 root 所有权及父目录权限，授权后再复查。缺工具、取消、认证未完成、
不可信路径和复查失败分别给出恢复提示。权限对整个可执行文件有效，核心升级替换文件后可能
需要重新授权；Ferry 安装包不自动执行 `setcap`。

Debian/Ubuntu 包补齐授权工具依赖并推荐桌面认证代理；Arch 包依赖 polkit 和 libcap。
NixOS 优先使用 `/run/wrappers/bin/sing-box`，通过系统声明式配置授予权限，不修改
`/nix/store`；显式 `SINGBOX_BINARY` 仍优先。

发行版差异、错误恢复与 NixOS 示例见 [Linux TUN 指南](docs/linux-tun.md)，运行时设计见
[架构文档](docs/architecture.md)。

## 已知不足

- 0.3.0 及以前的 APK 由 CI 临时生成的 debug 密钥签名，从这些版本升级需要卸载重装；从 0.3.1 起所有版本使用同一把密钥，可以直接覆盖升级。
- 只支持 arm64。其他架构需要用不同的 `-target` 再跑一次 `scripts/build-libbox.sh`。
- Android 的分应用代理可以把选中的可启动应用排除在 VPN 之外。
- Android 无法在 0.3.0 改名时保留数据，见「从 SingBox Client 升级」。
- Linux 上标题里的汉字使用系统的中文衬线字体；Android 上 Flutter 找不到它，会显示为黑体。
- 两种 Linux 安装包都做过结构检查——deb 成员顺序和 control 字段、`pacman -Qip` 元数据、root 所有权、`/usr/bin` 软链接、桌面启动项。Arch 包有日常使用经验；deb 还没有在真实系统上安装过。
- Linux 运行时只有基于模拟对象的单元测试，没有真实隧道测试：没有自动化测试会启动真实的 `sing-box`、创建 TUN 或写入真实的桌面代理设置。
- Windows 运行时只有静态检查和单元测试，没有真实的 UAC/TUN 会话；仍需要一台 Windows 机器来端到端验证网卡创建和路由回滚。
- Linux 没有特权辅助程序。TUN 依赖 `sing-box` 程序文件上的权限，通过 polkit 授予，包升级可能清除它，下次 TUN 连接会重新检查和申请。用 systemd 或 polkit 安装的辅助程序可以避免这一点。
- 只实现了 GNOME 和 KDE 的系统代理后端。在其他桌面上，该模式会启动内核，并在日志页说明无法设置桌面代理。
- 托盘需要面板上有东西来承载。GNOME 上这是 AppIndicator 扩展，默认没有安装；没有它图标就不会出现，关闭按钮会改为退出而不是隐藏。
- 托盘提示文字和点击事件只在 Windows 上有。Linux 的 AppIndicator 把菜单交给面板，不报告点击，所以菜单第一项就是唤回窗口的方式。
- 出口 IP 读数会请求第三方回显服务（`ip.sb`、`ifconfig.co`），它们能看到请求发出的地址。连接时和切换节点时会自动执行，并且走隧道；目前还没有关闭它的设置。旁边的刷新按钮在未连接时也能用，这时请求直接发出，显示的是你自己的地址——只有你点它时才会发生，从不自动发生。
- 自定义规则每条只有一个匹配条件、一个去向。需要同时满足两个条件的情况只能写配置文件，而本应用会生成配置，但不接受手工编辑。

## 安全

节点、订阅以及本地 API/代理凭据通过平台凭据库持久化。迁移时全部写入并回读确认后才删除旧偏好设置中的数据；凭据库不可用时停止初始化并保留数据，恢复页显示失败代码（不含任何凭据）。唯一例外是 Android Keystore 在保存过渡的数据之前就无法使用：该安装改用应用私有、排除备份的存储，因为用户无法修复厂商的 Keystore 故障。运行内存和临时引擎配置仍会包含凭据。「生成的配置」查看器在提醒后显示节点凭据，本地 API/代理凭据则始终脱敏。

Android 本地 HTTP/SOCKS 代理强制随机密码；桌面鉴权可选，默认关闭以兼容系统代理。设置中需主动操作才显示凭据，启用后外部客户端也必须支持鉴权。Android 备份和设备迁移排除应用凭据。

Android/Windows 已统一至 1.14.4 固定源码，保留依赖安全升级和 Hysteria 低 RTT 修复。2026-11-10 的实际链接依赖复扫未返回已知公告；普通分支与正式发布均阻断告警或扫描失败。这不代替设备、漏洞可达性和长时内存验收。体积和性能实测见[优化实施记录](docs/optimization-implementation-2026-11-10.md)。

切勿提交包含令牌的订阅链接、签名密钥库或生成的运行时状态。

## 许可证

GPL-3.0-or-later——见 [`LICENSE`](LICENSE)。Copyright 2026 WildAlley。

这个选择并非随意：Android 版链接了从 [sing-box](https://github.com/SagerNet/sing-box) 源码编译的 `libbox.aar`，而 sing-box 采用 GPLv3 *或更高版本*。分发的 APK 是一个组合作品，条款必须兼容。发布二进制前有两点值得了解：

- 任何拿到 APK 的人都有权获得对应源码。仓库是公开的，这就满足了这项义务。
- sing-box 额外附加了一条：未经事先同意，衍生作品不得使用其名称或暗示与其有关联。

官方 Linux 安装包内置补丁版 sing-box。[内核构建说明](patches/sing-box/README.md)列出了固定的源码版本和补丁。deb 在 `usr/share/doc/ferry/copyright` 中声明许可证，Arch 包在 `usr/share/licenses/ferry/LICENSE` 中附带许可证。
