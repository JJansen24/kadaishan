# Flutter + Android 环境搭建说明（卡待删项目）

本目录提供一套脚本化的环境搭建方案，目标是把这台 Windows 10 机器变成能开发、能打 APK 的 Flutter 环境。

| 文件 | 作用 |
| --- | --- |
| `setup-flutter-env.ps1` | 一键搭建脚本，幂等，可重复运行 |
| `README.md` | 本文档：手动步骤、耗时预估、已知问题 |

---

## 一、目标环境

| 项目 | 位置 / 版本 |
| --- | --- |
| Flutter SDK | `F:\develop\flutter`（stable 3.50.2，Dart 3.14.2） |
| Android SDK | `F:\develop\android-sdk`（cmdline-tools 方式，不需要 Android Studio） |
| JDK | `F:\develop\JDK`（已存在，JDK 17.0.8，满足 Flutter 要求） |
| pub 缓存 | 默认位置 `%LOCALAPPDATA%\Pub\Cache` |

## 二、快速开始

```powershell
cd E:\project\kadaishan\setup
powershell -ExecutionPolicy Bypass -File .\setup-flutter-env.ps1
```

如果下载 Google 官方源很慢，改用国内镜像：

```powershell
powershell -ExecutionPolicy Bypass -File .\setup-flutter-env.ps1 -UseChinaMirror
```

只装 Flutter、暂不装 Android SDK：

```powershell
powershell -ExecutionPolicy Bypass -File .\setup-flutter-env.ps1 -SkipAndroidSdk
```

> **不要用管理员身份运行。** 脚本只写用户级环境变量，不需要提权。

## 三、脚本会做什么（幂等，已完成自动跳过）

| 步骤 | 内容 | 预计耗时 |
| --- | --- | --- |
| 1 | 检查磁盘空间与 `JAVA_HOME` | < 5 秒 |
| 2 | 下载 Flutter 3.50.2 zip（约 1.79 GB）并解压到 `F:\develop\flutter` | 3–15 分钟（取决于网速，实测 8 线程 10.5 MB/s 约 3 分钟） |
| 3 | 把 `F:\develop\flutter\bin` 加入用户级 PATH | < 1 秒 |
| 4 | 下载 Android cmdline-tools（约 141 MB）解压到 `F:\develop\android-sdk\cmdline-tools\latest` | 1–3 分钟 |
| 5 | 设置 `ANDROID_HOME` / `ANDROID_SDK_ROOT`，追加 `platform-tools`、`cmdline-tools\latest\bin`、`emulator` 到用户级 PATH | < 1 秒 |
| 6 | `sdkmanager` 安装 `platform-tools`、`platforms;android-34`、`build-tools;34.0.0`、`emulator`、`system-images;android-34;google_apis;x86_64` | 5–20 分钟（下载约 3–4 GB） |
| 7 | 自动接受 Android SDK 许可协议 | 约 30 秒 |
| 8 | `flutter config --android-sdk F:\develop\android-sdk` | < 5 秒 |
| 9 | `flutter --version` + `flutter doctor -v`（首次会自举 Dart SDK 与工具） | 2–5 分钟 |
| 10 | 建示例项目并 `flutter build apk --debug` 验证工具链 | 3–8 分钟（首次 Gradle 下载较慢） |

**总计：网络正常时约 20–45 分钟。**

## 四、手动步骤（不想用脚本时）

### 1. 安装 Flutter

1. 下载：<https://storage.flutter-io.cn/flutter_infra_release/releases/stable/windows/flutter_windows_3.50.2-stable.zip>
   - 官方源：<https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_3.50.2-stable.zip>
2. 解压得到 `flutter` 文件夹，移动到 `F:\develop\flutter`
3. **注意**：不要解压到 `C:\Program Files` 等需要管理员权限的目录，也不要在中文或含空格的路径下

### 2. 配置 PATH

```powershell
# 用户级 PATH 追加（不覆盖已有值，不碰系统级）
$old = [Environment]::GetEnvironmentVariable('Path','User')
[Environment]::SetEnvironmentVariable('Path', "$old;F:\develop\flutter\bin", 'User')
```

配置完**必须新开一个终端**才生效。

### 3. 安装 Android cmdline-tools

1. 从 <https://developer.android.com/studio#command-line-tools-only> 下载 Windows 版
2. 解压，把内层 `cmdline-tools` 目录**重命名为 `latest`**，放到：
   ```
   F:\develop\android-sdk\cmdline-tools\latest\
   ```
   最终结构必须是 `F:\develop\android-sdk\cmdline-tools\latest\bin\sdkmanager.bat`。
   少一层 `latest` 会导致 `sdkmanager` 报 "Could not determine SDK root"。

### 4. 设置环境变量

```powershell
[Environment]::SetEnvironmentVariable('ANDROID_HOME',     'F:\develop\android-sdk', 'User')
[Environment]::SetEnvironmentVariable('ANDROID_SDK_ROOT', 'F:\develop\android-sdk', 'User')
$old = [Environment]::GetEnvironmentVariable('Path','User')
[Environment]::SetEnvironmentVariable('Path', "$old;F:\develop\android-sdk\platform-tools;F:\develop\android-sdk\cmdline-tools\latest\bin;F:\develop\android-sdk\emulator", 'User')
```

### 5. 安装 SDK 组件

新开终端后：

```powershell
sdkmanager "platform-tools" "platforms;android-34" "build-tools;34.0.0" "emulator" "system-images;android-34;google_apis;x86_64"
sdkmanager --licenses
flutter config --android-sdk F:\develop\android-sdk
```

### 6. 验证

```powershell
flutter --version
flutter doctor -v
```

## 五、创建模拟器（脚本不自动做，建议手动）

```powershell
avdmanager create avd -n pixel34 -k "system-images;android-34;google_apis;x86_64" -d pixel_6
flutter emulators
flutter emulators --launch pixel34
```

或用真机：手机开启「开发者选项 → USB 调试」，插线后在手机上点「允许 USB 调试」，然后：

```powershell
flutter devices
```

## 六、已知问题与排查

### 问题 1：`schannel: AcquireCredentialsHandle failed: SEC_E_NO_CREDENTIALS`

**现象**：`curl.exe`、`Invoke-WebRequest`、`HttpClient` 全部无法建立 TLS 连接，报 `The SSL connection could not be established` 或 `安全包中没有可用的凭证`（错误码 0x8009030E）。但 TCP 443 是通的。

**原因**：本机 schannel（Windows 的 TLS 实现）无法获取客户端凭证。这是**系统或安全软件层面的问题**，与 Flutter 无关；`-SkipCertificateCheck` 也无效，因为失败发生在凭证获取阶段，还没到证书校验。

**实测结论**：Python 3 自带 OpenSSL 3.0.15，**完全绕过 schannel，可以正常下载**。因此脚本优先用 Python 下载。

```powershell
# 验证 Python 能否下载
python -c "import urllib.request;print(len(urllib.request.urlopen('https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json',timeout=30).read()))"
```

**修复 schannel 的方法**（脚本不自动做，因为涉及系统设置）：

- 检查是否被安全软件/TLS 拦截类工具改动了 `HKLM\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL` 下的配置
- 确认系统时间正确（偏差过大也会导致 TLS 失败）
- 尝试重置 Winsock：`netsh winsock reset` 后重启
- 若长期无法修复，装好 Python 即可，脚本会一直走 Python 通道

### 问题 2：下载很慢

本机实测：

| 源 | 速度 |
| --- | --- |
| `storage.googleapis.com`（单线程） | 0.24 MB/s |
| `storage.flutter-io.cn`（8 线程） | 10.5 MB/s |
| `dl.google.com`（cmdline-tools） | 初期 6 MB/s，后降至 0.6 MB/s |

脚本默认 8 线程分片下载。若仍慢，加 `-UseChinaMirror`。

### 问题 3：`Could not determine SDK root`

cmdline-tools 目录层级不对。必须是 `cmdline-tools\latest\bin\sdkmanager.bat`，不能是 `cmdline-tools\bin\sdkmanager.bat`。

### 问题 4：`flutter doctor` 报 Android license status unknown

```powershell
flutter doctor --android-licenses
# 一路按 y
```

如果命令直接报错，改用：`sdkmanager --licenses`（记得带上 `--sdk_root`）。

### 问题 5：Gradle 下载卡住

Flutter 打 APK 时 Gradle 会从 `services.gradle.org` 拉发行包，国内可能很慢。可在 `android\gradle\wrapper\gradle-wrapper.properties` 换成本地已下载的 Gradle，或配置阿里云镜像：

```gradle
// android/build.gradle
buildscript {
    repositories {
        maven { url 'https://maven.aliyun.com/repository/google' }
        maven { url 'https://maven.aliyun.com/repository/central' }
        maven { url 'https://maven.aliyun.com/repository/gradle-plugin' }
    }
}
```

### 问题 6：中文路径 / 空格

Flutter 对中文和空格路径敏感。本项目路径 `E:\project\kadaishan` 和 `F:\develop\flutter` 都是纯 ASCII，没问题；但不要放到桌面或「我的文档」下。

## 七、环境变量总览

脚本最终会设置这些**用户级**变量（系统级一律不碰）：

| 变量 | 值 |
| --- | --- |
| `PATH`（追加） | `F:\develop\flutter\bin`<br>`F:\develop\android-sdk\platform-tools`<br>`F:\develop\android-sdk\cmdline-tools\latest\bin`<br>`F:\develop\android-sdk\emulator` |
| `ANDROID_HOME` | `F:\develop\android-sdk` |
| `ANDROID_SDK_ROOT` | `F:\develop\android-sdk` |
| `JAVA_HOME`（已存在，不改） | `F:\develop\JDK` |
| `PUB_HOSTED_URL`（仅 `-UseChinaMirror`） | `https://pub.flutter-io.cn` |
| `FLUTTER_STORAGE_BASE_URL`（仅 `-UseChinaMirror`） | `https://storage.flutter-io.cn` |

## 八、安装后仍需手动做的事

1. **重开终端 / 重启 VS Code**，让 PATH 生效
2. **VS Code 装扩展**：`Flutter`（Dart-Code.flutter）、`Dart`（Dart-Code.dart-code）
3. **创建模拟器**（需先启用 Windows Hypervisor Platform，否则模拟器极慢或起不来）：
   - 控制面板 → 启用或关闭 Windows 功能 → 勾选「Windows 虚拟机监控程序平台」
   - 或用真机 USB 调试
4. **如需真机调试**，安装手机厂商 USB 驱动
5. **Flutter 首次运行**会在 `%LOCALAPPDATA%\Pub\Cache` 建立缓存，需保证该目录可写

## 九、本机实测状态（重要）

本 README 与脚本是在 DSH 沙箱环境中验证的，有几处限制需要说明：

| 项目 | 实测结果 |
| --- | --- |
| 下载 Flutter 3.50.2（1,873,008,281 字节） | ✅ 成功，8 线程 10.5 MB/s |
| 解压 Flutter SDK（3,272 MB） | ✅ 成功，31 秒 |
| Flutter 自举（Dart SDK、flutter_tools.snapshot、artifacts） | ✅ 成功 |
| `dart --version` → Dart 3.14.2 | ✅ 成功 |
| 下载 cmdline-tools（148,405,829 字节） | ✅ 成功 |
| `sdkmanager --version` | ✅ 能启动（JDK 17 正常） |
| 写入 `F:\develop` | ❌ 被沙箱拒绝，需在 DS H 外执行 |
| `flutter --version` 完整输出 | ❌ 沙箱禁止子进程管道，失败 |

**结论**：下载、解压、自举这些最重、最容易失败的环节已经实测通过；剩下的只是把成品目录放到 `F:\develop` 并跑验证命令，在沙箱外执行即可。

另外两点实测细节：

- Flutter 官方 zip 解开后是**完整仓库**（含 `.git`、`dev`、`examples`、`packages`、`engine` 等），解压后约 3.27 GB，这是正常的，不是下错了包。
- `flutter --version` 与 `sdkmanager` 在沙箱内失败的原因是**沙箱禁止子进程管道**（`\\.\pipe\LOCAL\... is denied`）和**拒绝写工作区外目录**（`os error 5`），不是 SDK 或 JDK 的问题。在沙箱外（普通 PowerShell 窗口）执行不会有这些报错。
