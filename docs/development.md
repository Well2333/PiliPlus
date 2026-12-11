# 开发指南

以下命令从包含 `pubspec.yaml` 的仓库根目录执行。一起看的使用方式、协议约定及多端人工验收见[一起看指南](guidelines/videotogether.md)。

## 环境要求

| 工具 | 项目要求与依据 |
| --- | --- |
| Flutter | `.fvmrc` 与 `pubspec.yaml` 当前均指定 `3.47.9`；CI 通过 `flutter-version-file: pubspec.yaml` 选取版本 |
| Dart | `pubspec.yaml` 声明 `>=3.13.0`，使用所选 Flutter SDK 附带的 Dart |
| Git | 用于仓库管理、Git 类型依赖与补丁；保留已跟踪的 `pubspec.lock` |
| PowerShell | `lib/scripts/*.ps1` 所用脚本环境；跨平台 CI 使用 `pwsh` |
| Windows 构建工具 | Visual Studio 的“使用 C++ 的桌面开发”工作负载，按 [Flutter Windows 配置](https://docs.flutter.dev/platform-integration/windows/setup)检查 |
| Android 构建工具 | JDK 17，以及 `android/app/build.gradle.kts` 所列 SDK；当前 `compileSdk` 和 `targetSdk` 为 37，CI 使用 Java 17 |

SDK 安装参照 [Flutter 手动安装](https://docs.flutter.dev/install/manual)，指定版本从 [SDK 归档](https://docs.flutter.dev/install/archive)查找。FVM 是可选的版本管理方式；使用 FVM 时，应确保 Flutter 和 Dart 命令均来自同一项目 SDK。版本声明变化时同时核对 `.fvmrc`、`pubspec.yaml`、锁文件和 CI，避免只修改其中一处。

安装后检查：

```powershell
git status --short --branch
flutter --version
dart --version
flutter doctor -v
```

`flutter doctor -v` 的平台工具链检查通过后再构建对应平台。已有 `.dart_tool/`、`build/` 或旧构建产物不能代替当前 SDK 和工具链检查。

## 依赖初始化与项目补丁

```powershell
flutter pub get
```

首次解析会从包服务和 `pubspec.yaml` 指定的 Git 仓库获取依赖。沿用 `pubspec.lock`，检查执行后的锁文件差异，不用 `pub upgrade` 代替初始化。SDK、平台插件和依赖缓存均可能需要额外下载；离线时不能据旧缓存认定初始化完成。

本项目依赖 Flutter SDK 及 `material_ui`、`cupertino_ui` 的补丁，单独执行 `pub get` 不等于构建环境就绪。补丁清单及平台差异以 [`lib/scripts/patch.ps1`](../lib/scripts/patch.ps1) 为准，调用顺序以相应平台的 [CI 工作流](../.github/workflows/)为准。

现有补丁脚本面向 CI，依赖 `FLUTTER_ROOT` 和 `GITHUB_WORKSPACE`，并包含以下副作用：

- 在当前进程设置 Git 作者与提交者环境变量，修改 Flutter SDK 文件；Android/Linux 路径还执行 SDK 的 `git reset --hard HEAD`。
- 删除后重新获取 `material_ui` 缓存，修改包缓存及部分项目补丁文件；iOS 路径还修改应用源码。
- 内部执行 `flutter pub get`，不保证离线或重复执行成功。

本机开发须先审查对应平台分支，并在项目专用、可重建的 SDK 与依赖缓存中适配补丁流程。不要把该脚本直接作为共享 SDK 的一键初始化命令。下方启动、测试和构建示例均以依赖解析和所需补丁已完成为前提。

## 启动与本地构建

```powershell
flutter devices
flutter run -d windows --no-pub
```

Android 等其他平台从 `flutter devices` 选取设备后，使用 `flutter run -d <设备标识> --no-pub`。应用入口为 `lib/main.dart`。

本地构建示例：

```powershell
flutter build windows --debug --no-pub
flutter build apk --debug --no-pub
```

只执行目标平台对应的命令；Windows 与 Android 的工具链相互独立。安装包、签名、版本注入和发布参数使用既有工作流：

Android 发行构建使用 `flutter build apk --release --split-per-abi`，保留正常的依赖检查和发行模式插件注册生成，不加 `--no-pub`。包含 `integration_test` 等开发依赖时，旧的注册器可能引用发行版未包含的原生测试插件，导致 Java 编译失败。继续沿用 `pubspec.lock`，不要用升级依赖或删除测试依赖规避该问题。

| 平台 | 构建与分发入口 |
| --- | --- |
| Android | [build.yml](../.github/workflows/build.yml) |
| Windows x64 | [win_x64.yml](../.github/workflows/win_x64.yml)，Flutter Release 构建后复用 `package-local.ps1` 与 Inno Setup，附带 Visual C++ 运行库 |
| Linux x64 | [linux_x64.yml](../.github/workflows/linux_x64.yml) |
| iOS | [ios.yml](../.github/workflows/ios.yml) |
| macOS | [mac.yml](../.github/workflows/mac.yml) |

GitHub Actions 可手动运行 `Build for Windows x64` 并选择目标分支；不填写发布标签时只生成安装器与便携包的 Actions artifacts。

Windows 本地打包可直接使用 Inno Setup 6 编译器，无需激活全局 Fastforge。先完成补丁、测试及 `flutter build windows --release --no-pub`，再执行：

```powershell
./windows/packaging/exe/package-local.ps1 -CompilerPath '你的 Inno Setup 目录/ISCC.exe'
```

默认产物位于 `build/delivery/`，包括 x64 安装 EXE 与完整运行目录的便携 ZIP；可用 `-Version`、`-PackageLabel` 和 `-OutputDirectory` 指定交付标识及目录。脚本复用现有配置/模板，不修改 `pubspec.yaml` 或上传产物。安装器使用 Windows 应用关闭协调，不强制终止所有同名进程。发行元数据可通过 `--dart-define-from-file` 指定，与平台数字版本分开；本地未提交构建应明确标记。

安装器为当前用户安装，快捷方式、开机启动及 `bilibili:` 协议注册保持相同用户范围，不要求管理员权限。目标为原生 Windows x64；本地构建没有代码签名证书时，安装包为未签名版本。

本地打包脚本从 Visual Studio 的 `VC/Redist/MSVC/<版本>/x64/Microsoft.VC*.CRT` 目录附带可再分发运行库，供应用目录内加载；也可用 `-RuntimeDirectory` 指定匹配目录，缺少必要 DLL 时拒绝打包。遵循 [Microsoft 的可再分发文件清单](https://learn.microsoft.com/en-us/visualstudio/releases/2022/redistribution)与 [Flutter Windows 分发说明](https://docs.flutter.dev/platform-integration/windows/building)。不要从任意 DLL 下载站取代运行库，也不分发编译器或 DebugCRT。

桌面端冒烟测试可在启动进程时设置 `PILIPLUS_DATA_DIR` 为工作树外的绝对目录，隔离账号/设置、WebView、缓存和日志；未设置时沿用标准数据位置。不要指向已有真实资料目录。通过便携包运行即可验证启动，不必覆盖本机已有安装或注册协议。

[`lib/scripts/build.ps1`](../lib/scripts/build.ps1) 会改写 `pubspec.yaml`、生成发布参数文件并写入 `GITHUB_ENV`；普通本地调试无需执行它。CI 还包含 artifact 上传和 Release 步骤，执行本地构建命令与触发分发工作流应分别处理。

## 验证与维护

通用命令与参数参见 [Flutter CLI](https://docs.flutter.dev/reference/flutter-cli) 和 [Dart 格式化](https://dart.dev/tools/dart-format)。依赖与补丁就绪后运行：

```powershell
flutter analyze --no-pub
flutter test --no-pub
```

一起看相关改动可先运行定向测试：

```powershell
flutter test --no-pub test/services/video_together
```

Windows 实际应用/播放器集成测试使用 `integration_test`，与 `test/` 下的单元测试分别执行。先启动同频服务，再用全新独立资料目录运行，避免读取已有账号与设置：

```powershell
$env:PILIPLUS_DATA_DIR = 'C:/PiliPlus-integration-profile'
flutter test integration_test/pilisync_app_test.dart -d windows --no-pub --dart-define=PILISYNC_TEST_SERVER=http://127.0.0.1:8787
```

该测试会启动原生应用，操作设置及房间页面，以独立协议成员验证真实播放器的双向操作、桌面失焦、跟随开关和恢复连接。测试房间名自动生成；B 站媒体访问需要网络，可通过 `PILISYNC_TEST_BVID` 指定可播放的公开视频。该测试不覆盖两台实体设备、移动端或实际丢包网络。

同频（PiliSync v3）服务端独立放在工作根的 `pilisync-server/`，采用 Go 1.27+ 单文件、纯内存运行；部署和反代方式见该项目 README，客户端设置见[同频指南](guidelines/pilisync.md)。服务端先执行 `go test ./...`、`go vet ./...` 和 `go build -o dist/pilisync-server-windows-amd64.exe ./cmd/pilisync-server`。客户端根设置 `PILISYNC_SERVER_ROOT` 后运行 `flutter test --no-pub test/services/pilisync`；也可用 `PILISYNC_SERVER_BINARY` 指定其他平台二进制。未设置服务端路径时真实联调用例明确跳过。Windows 全应用测试还需要 C++ 工具链和项目补丁。

账号删除竞态的回归测试位于 `test/utils/accounts/deleted_account_test.dart`。新增回归测试放在 `test/`，与相关实现共同维护；该目录应保持可被 Git 跟踪。

格式检查只针对本次改动的 Dart 文件。例如，修改一起看模块时可以执行：

```powershell
dart format --output=none --set-exit-if-changed lib/services/video_together test/services/video_together
git diff --check
```

静态规则沿用 [`analysis_options.yaml`](../analysis_options.yaml)。需要更新生成代码时，先确认对应生成器和输入；Android JNI 生成入口见 [`tool/README.md`](../tool/README.md)，不把代码生成作为每次初始化的必跑步骤。

修改一起看协议、导航、控制权、播放器或后台/PiP 生命周期时，同步[一起看指南](guidelines/videotogether.md)并完成其中相关的人工验收，兼顾未加入房间时的普通播放。构建通过不能代替多设备运行验证；指南中的历史测试结果仅适用于其注明的基线和环境。
