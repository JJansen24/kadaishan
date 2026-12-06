<#
.SYNOPSIS
    卡待删项目 —— Flutter + Android 开发环境一键搭建脚本（Windows）

.DESCRIPTION
    幂等脚本：重复运行不会报错，已完成的步骤会自动跳过。
    每个步骤都有中文进度输出；失败时给出明确原因和处理建议。

    安装目标（可通过参数覆盖）：
        Flutter SDK  -> F:\develop\flutter
        Android SDK  -> F:\develop\android-sdk

.NOTES
    本脚本会写入 F:\develop 与用户级环境变量，请以普通用户身份运行，
    不要用「管理员」以外的特殊权限运行；不需要 UAC 提权。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\setup-flutter-env.ps1

.EXAMPLE
    # 指定 Flutter 版本与国内镜像
    powershell -ExecutionPolicy Bypass -File .\setup-flutter-env.ps1 -FlutterVersion 3.50.2 -UseChinaMirror
#>

[CmdletBinding()]
param(
    [string]$FlutterRoot = 'F:\develop\flutter',
    [string]$AndroidSdkRoot = 'F:\develop\android-sdk',
    [string]$FlutterVersion = '3.50.2',
    [string]$AndroidApiLevel = '34',
    [string]$BuildToolsVersion = '34.0.0',
    [string]$SystemImage = 'system-images;android-34;google_apis;x86_64',
    [switch]$UseChinaMirror,
    [switch]$SkipAndroidSdk,
    [switch]$SkipApkCheck
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# ============================================================================
# 基础工具函数
# ============================================================================

$script:StepNo = 0
$script:StartTime = Get-Date

function Write-Step {
    param([string]$Title)
    $script:StepNo++
    Write-Host ''
    Write-Host ('=' * 70) -ForegroundColor Cyan
    Write-Host ("步骤 {0}：{1}" -f $script:StepNo, $Title) -ForegroundColor Cyan
    Write-Host ('=' * 70) -ForegroundColor Cyan
}

function Write-Ok      { param([string]$m) Write-Host "  [成功] $m" -ForegroundColor Green }
function Write-Info    { param([string]$m) Write-Host "  [信息] $m" -ForegroundColor Gray }
function Write-Skip    { param([string]$m) Write-Host "  [跳过] $m" -ForegroundColor DarkGray }
function Write-Warn    { param([string]$m) Write-Host "  [警告] $m" -ForegroundColor Yellow }
function Write-Fail    { param([string]$m) Write-Host "  [失败] $m" -ForegroundColor Red }

function Stop-Step {
    param(
        [string]$Reason,
        [string]$Hint
    )
    Write-Fail $Reason
    if ($Hint) {
        Write-Host ''
        Write-Host "  >>> 处理建议：$Hint" -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host ("环境搭建中止。已用时间：{0:mm\:ss}" -f ((Get-Date) - $script:StartTime)) -ForegroundColor Red
    exit 1
}

# 检测 Python（本次实测：系统自带的 schannel TLS 无法连接 Google，
# 而 Python 自带 OpenSSL，可正常下载。详见 README 的「已知问题」）
function Get-PythonExe {
    foreach ($cand in @('python', 'python3', 'py')) {
        $cmd = Get-Command $cand -ErrorAction SilentlyContinue
        if ($cmd) {
            # 验证真能跑（排除 Windows 商店的占位 python.exe）
            try {
                $v = & $cmd.Source -c "import sys; print(sys.version_info[0])" 2>$null
                if ("$v".Trim() -eq '3') { return $cmd.Source }
            } catch { }
        }
    }
    return $null
}

# ============================================================================
# 下载器：优先 Python（OpenSSL），回退 curl --ssl-no-revoke
# ============================================================================

function Invoke-Download {
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$Destination,
        [string]$Label = '文件',
        [int]$Parallel = 8
    )

    $dir = Split-Path -Parent $Destination
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    if ((Test-Path $Destination) -and ((Get-Item $Destination).Length -gt 0)) {
        Write-Skip "$Label 已存在，跳过下载：$Destination"
        return
    }

    $py = Get-PythonExe
    if ($py) {
        Write-Info "使用 Python（OpenSSL）下载 $Label ..."
        $script = @'
import sys, os, time, threading, urllib.request, urllib.error

url, dest, nthreads = sys.argv[1], sys.argv[2], int(sys.argv[3])
part = dest + ".part"
os.makedirs(os.path.dirname(dest), exist_ok=True)

try:
    head = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "dsh-setup"})
    hr = urllib.request.urlopen(head, timeout=60)
    total = int(hr.headers.get("Content-Length") or 0)
    ranges = hr.headers.get("Accept-Ranges", "")
except Exception as e:
    print("HEADFAIL", type(e).__name__, str(e)[:200]); sys.exit(2)

if total <= 0:
    print("NOSIZE"); sys.exit(2)

print("SIZE %.2f MB" % (total / 1048576.0), flush=True)

if nthreads <= 1 or "bytes" not in ranges:
    req = urllib.request.Request(url, headers={"User-Agent": "dsh-setup"})
    got = 0; t0 = time.time(); last = t0
    with open(part, "wb") as f:
        with urllib.request.urlopen(req, timeout=60) as r:
            while True:
                c = r.read(1 << 18)
                if not c: break
                f.write(c); got += len(c)
                if time.time() - last > 5:
                    print("PROGRESS %.1f%% %.2fMB/s" % (100.0 * got / total, got / 1048576.0 / max(time.time() - t0, .01)), flush=True)
                    last = time.time()
    os.replace(part, dest)
    print("DONE bytes=%d" % os.path.getsize(dest), flush=True)
    sys.exit(0)

chunk = total // nthreads
segs = [(i * chunk, (total - 1) if i == nthreads - 1 else (i + 1) * chunk - 1) for i in range(nthreads)]
with open(part, "wb") as f: f.truncate(total)

lock = threading.Lock(); done = [0]; errs = []; t0 = time.time()

def worker(s, e):
    try:
        for _ in range(5):
            try:
                got = s
                rq = urllib.request.Request(url, headers={"User-Agent": "dsh-setup", "Range": "bytes=%d-%d" % (s, e)})
                rr = urllib.request.urlopen(rq, timeout=60)
                with open(part, "r+b") as f:
                    f.seek(got)
                    while got <= e:
                        c = rr.read(min(1 << 18, e - got + 1))
                        if not c: break
                        f.write(c); got += len(c)
                        with lock: done[0] += len(c)
                if got > e: return
            except Exception as ex:
                errs.append(str(ex)[:120]); time.sleep(1.5)
    except Exception as ex:
        errs.append(str(ex)[:120])

ths = [threading.Thread(target=worker, args=sg, daemon=True) for sg in segs]
for t in ths: t.start()
last = time.time()
while any(t.is_alive() for t in ths):
    time.sleep(2)
    if time.time() - last > 5:
        el = time.time() - t0
        print("PROGRESS %.1f%% %.2fMB/s" % (100.0 * done[0] / total, done[0] / 1048576.0 / max(el, .01)), flush=True)
        last = time.time()
for t in ths: t.join()

sz = os.path.getsize(part)
if sz == total:
    os.replace(part, dest); print("DONE bytes=%d" % sz, flush=True); sys.exit(0)
print("INCOMPLETE %d/%d %s" % (sz, total, errs[:2]), flush=True); sys.exit(3)
'@
        $tmpPy = Join-Path ([System.IO.Path]::GetTempPath()) ("dsh_dl_{0}.py" -f ([guid]::NewGuid().ToString('N')))
        Set-Content -Path $tmpPy -Value $script -Encoding UTF8
        try {
            & $py $tmpPy $Url $Destination $Parallel
            $code = $LASTEXITCODE
        } finally {
            Remove-Item $tmpPy -Force -ErrorAction SilentlyContinue
        }
        if ($code -eq 0 -and (Test-Path $Destination)) {
            Write-Ok "$Label 下载完成（$([math]::Round((Get-Item $Destination).Length / 1MB, 1)) MB）"
            return
        }
        Write-Warn "Python 下载失败（退出码 $code），尝试 curl 回退..."
    }

    # 回退：curl（注意 curl.exe 在本机走 schannel，需 --ssl-no-revoke）
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        Write-Info "使用 curl.exe 回退下载..."
        & $curl.Source -L --ssl-no-revoke --fail --retry 3 --connect-timeout 30 -o $Destination $Url
        if ($LASTEXITCODE -eq 0 -and (Test-Path $Destination)) {
            Write-Ok "$Label 下载完成"
            return
        }
        Write-Fail "curl 下载失败，退出码 $LASTEXITCODE"
    }

    Stop-Step "无法下载 $Label：$Url" @"
1) 安装 Python 3（https://www.python.org/downloads/windows/），本脚本会用它的 OpenSSL 下载；
2) 或手动用浏览器下载后放到：$Destination
3) 若浏览器也失败，请检查代理是否开启（本机曾配置 127.0.0.1:7890）。
"@
}

# ============================================================================
# 环境变量：安全追加用户级 PATH（绝不触碰系统级）
# ============================================================================

function Add-UserPath {
    param([Parameter(Mandatory)][string]$Dir)
    $Dir = $Dir.TrimEnd('\')

    # 先读原始值（不用 [Environment]::GetEnvironmentVariable，避免已展开的 %VAR%）
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    try {
        $raw = $key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $parts = @($raw -split ';' | Where-Object { $_ -ne '' })

        $exists = $parts | Where-Object { $_.TrimEnd('\') -ieq $Dir }
        if ($exists) {
            Write-Skip "用户级 PATH 已包含：$Dir"
            return
        }

        $newParts = $parts + $Dir
        $newValue = ($newParts -join ';')
        $key.SetValue('Path', $newValue, [Microsoft.Win32.RegistryValueKind]::ExpandString)
        Write-Ok "用户级 PATH 已追加：$Dir"
    }
    finally {
        $key.Close()
    }

    # 同步到当前进程，让后续步骤立即可用
    if (($env:Path -split ';') -notcontains $Dir) {
        $env:Path = ($env:Path.TrimEnd(';') + ';' + $Dir)
    }

    # 广播环境变量变更，让新开的终端立即生效
    if (-not ('Win32.NativeMethods' -as [type])) {
        Add-Type -Namespace Win32 -Name NativeMethods -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam,
    string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@
    }
    $HWND_BROADCAST = [IntPtr]0xffff
    $WM_SETTINGCHANGE = 0x1A
    $result = [UIntPtr]::Zero
    [void][Win32.NativeMethods]::SendMessageTimeout($HWND_BROADCAST, $WM_SETTINGCHANGE, [UIntPtr]::Zero,
        'Environment', 2, 5000, [ref]$result)
}

function Set-UserEnv {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Value
    )
    $current = [Environment]::GetEnvironmentVariable($Name, 'User')
    if ($current -eq $Value) {
        Write-Skip "$Name 已是 $Value"
    }
    else {
        [Environment]::SetEnvironmentVariable($Name, $Value, 'User')
        Write-Ok "已设置用户级 $Name = $Value"
    }
    Set-Item -Path "Env:$Name" -Value $Value
}

# ============================================================================
# 主流程
# ============================================================================

Write-Host ''
Write-Host '  卡待删 —— Flutter + Android 环境搭建' -ForegroundColor White
Write-Host '  （幂等脚本，可安全重复运行）' -ForegroundColor DarkGray
Write-Info "Flutter 目标目录 : $FlutterRoot"
Write-Info "Android 目标目录 : $AndroidSdkRoot"
Write-Info "Flutter 版本     : $FlutterVersion"
Write-Info "Android API      : $AndroidApiLevel / BuildTools $BuildToolsVersion"

# ---------------------------------------------------------------------------
Write-Step '检查磁盘空间与前置条件'

foreach ($p in @($FlutterRoot, $AndroidSdkRoot)) {
    $drive = (Split-Path -Qualifier $p)
    if (-not (Test-Path $drive)) {
        Stop-Step "磁盘 $drive 不存在，无法安装到 $p" "请用 -FlutterRoot / -AndroidSdkRoot 指定其他盘符。"
    }
    $free = (Get-PSDrive -Name $drive.TrimEnd(':') -ErrorAction SilentlyContinue).Free
    if ($null -ne $free -and $free -lt 8GB) {
        Stop-Step ("磁盘 {0} 剩余空间不足（仅 {1:N1} GB）" -f $drive, ($free / 1GB)) `
            "Flutter SDK 约 3 GB、Android SDK 约 5 GB，请清理空间后重试。"
    }
    Write-Ok ("{0} 剩余空间 {1:N1} GB" -f $drive, ($free / 1GB))
}

# Java 检查（Flutter 打 APK 需要 JDK 17+）
$javaHome = [Environment]::GetEnvironmentVariable('JAVA_HOME', 'User')
if (-not $javaHome) { $javaHome = $env:JAVA_HOME }
if ($javaHome -and (Test-Path (Join-Path $javaHome 'bin\javac.exe'))) {
    Push-Location
    try {
        $jv = (& (Join-Path $javaHome 'bin\javac.exe') -version 2>&1) -join ' '
        Write-Ok "JAVA_HOME = $javaHome （$jv）"
    }
    catch { Write-Warn "JAVA_HOME 存在但 javac 执行异常：$javaHome" }
    Pop-Location
}
else {
    Write-Warn "未找到可用的 JAVA_HOME（当前：$javaHome）"
    Write-Info "Flutter 构建 APK 需要 JDK 17 及以上，请在装完环境后手动安装并设置 JAVA_HOME。"
}

# ---------------------------------------------------------------------------
Write-Step "下载并解压 Flutter SDK 到 $FlutterRoot"

$flutterExe = Join-Path $FlutterRoot 'bin\flutter.bat'
if (Test-Path $flutterExe) {
    Write-Skip "Flutter SDK 已存在：$FlutterRoot"
}
else {
    if (Test-Path $FlutterRoot) {
        $content = @(Get-ChildItem $FlutterRoot -Force -ErrorAction SilentlyContinue)
        if ($content.Count -gt 0 -and $content[0].Name -ne 'flutter') {
            Write-Warn "$FlutterRoot 已存在且非空，但未找到 bin\flutter.bat。"
            Stop-Step "目标目录结构与预期不符" "请手动清空 $FlutterRoot 后重跑，或改用 -FlutterRoot 指定新目录。"
        }
    }

    $baseUrl = if ($UseChinaMirror) {
        "https://storage.flutter-io.cn/flutter_infra_release/releases"
    }
    else {
        "https://storage.googleapis.com/flutter_infra_release/releases"
    }
    $zipName = "flutter_windows_$FlutterVersion-stable.zip"
    $zipUrl = "$baseUrl/stable/windows/$zipName"

    $stageZip = Join-Path ([System.IO.Path]::GetTempPath()) $zipName
    Write-Info "下载地址：$zipUrl"
    Invoke-Download -Url $zipUrl -Destination $stageZip -Label 'Flutter SDK' -Parallel 8

    Write-Info '解压中（约 1.8 GB，可能需要 2-5 分钟）...'
    $tmpExtract = Join-Path ([System.IO.Path]::GetTempPath()) ("flutter_extract_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmpExtract -Force | Out-Null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($stageZip, $tmpExtract)
        $src = Join-Path $tmpExtract 'flutter'
        if (-not (Test-Path (Join-Path $src 'bin\flutter.bat'))) {
            Stop-Step "压缩包结构异常：未找到 bin\flutter.bat" '请确认下载的 zip 是否完整。'
        }
        if (Test-Path $FlutterRoot) { Remove-Item $FlutterRoot -Recurse -Force }
        New-Item -ItemType Directory -Path (Split-Path -Parent $FlutterRoot) -Force | Out-Null
        Move-Item -Path $src -Destination $FlutterRoot
        Write-Ok "已解压到 $FlutterRoot"
    }
    finally {
        if (Test-Path $tmpExtract) { Remove-Item $tmpExtract -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path $stageZip) { Remove-Item $stageZip -Force -ErrorAction SilentlyContinue }
    }
}

# ---------------------------------------------------------------------------
Write-Step '配置 Flutter 环境变量'

Add-UserPath -Dir (Join-Path $FlutterRoot 'bin')

if ($UseChinaMirror) {
    Set-UserEnv -Name 'PUB_HOSTED_URL' -Value 'https://pub.flutter-io.cn'
    Set-UserEnv -Name 'FLUTTER_STORAGE_BASE_URL' -Value 'https://storage.flutter-io.cn'
}

# ---------------------------------------------------------------------------
if (-not $SkipAndroidSdk) {

    Write-Step "下载并解压 Android cmdline-tools 到 $AndroidSdkRoot"

    $sdkManagerBat = Join-Path $AndroidSdkRoot 'cmdline-tools\latest\bin\sdkmanager.bat'
    if (Test-Path $sdkManagerBat) {
        Write-Skip "cmdline-tools 已存在：$sdkManagerBat"
    }
    else {
        # 从 Google 官方仓库清单解析 cmdline-tools;latest 的 zip 名
        $repoXml = 'https://dl.google.com/android/repository/repository2-1.xml'
        $zipFile = $null
        try {
            $pyExe = Get-PythonExe
            if ($pyExe) {
                $probe = @'
import urllib.request, re, sys
txt = urllib.request.urlopen(urllib.request.Request(sys.argv[1], headers={"User-Agent":"dsh-setup"}), timeout=60).read().decode("utf-8","replace")
m = re.search(r'<remotePackage path="cmdline-tools;latest".*?</remotePackage>', txt, re.S)
if not m: print("NOTFOUND"); sys.exit(2)
for a in re.finditer(r'<archive>.*?</archive>', m.group(0), re.S):
    blk = a.group(0)
    h = re.search(r'<host-os>(\w+)</host-os>', blk)
    u = re.search(r'<url>([^<]+)</url>', blk)
    if h and h.group(1) == 'windows' and u:
        print(u.group(1)); break
'@
                $tmpProbe = Join-Path ([System.IO.Path]::GetTempPath()) ("dsh_probe_{0}.py" -f ([guid]::NewGuid().ToString('N')))
                Set-Content -Path $tmpProbe -Value $probe -Encoding UTF8
                try {
                    $zipFile = (& $pyExe $tmpProbe $repoXml | Select-Object -First 1)
                } finally { Remove-Item $tmpProbe -Force -ErrorAction SilentlyContinue }
            }
        }
        catch {
            Write-Warn "解析仓库清单失败：$($_.Exception.Message)"
        }

        if (-not $zipFile) {
            # 清单解析失败时的已知可用回退文件名
            $zipFile = 'commandlinetools-win-17093898_latest.zip'
            Write-Warn "改用已知回退文件名：$zipFile"
        }
        else {
            $zipFile = "$zipFile".Trim()
            Write-Info "解析到最新 cmdline-tools：$zipFile"
        }

        $cmdZip = Join-Path ([System.IO.Path]::GetTempPath()) $zipFile
        Invoke-Download -Url "https://dl.google.com/android/repository/$zipFile" -Destination $cmdZip -Label 'Android cmdline-tools' -Parallel 4

        Write-Info '解压 cmdline-tools ...'
        $tmpCmd = Join-Path ([System.IO.Path]::GetTempPath()) ("cmdline_extract_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpCmd -Force | Out-Null
        try {
            Expand-Archive -Path $cmdZip -DestinationPath $tmpCmd -Force
            # 官方 zip 内层目录就叫 cmdline-tools，需要放到 cmdline-tools\latest
            $inner = Join-Path $tmpCmd 'cmdline-tools'
            if (-not (Test-Path $inner)) { $inner = $tmpCmd }

            $latestDir = Join-Path $AndroidSdkRoot 'cmdline-tools\latest'
            if (Test-Path $latestDir) { Remove-Item $latestDir -Recurse -Force }
            New-Item -ItemType Directory -Path (Split-Path -Parent $latestDir) -Force | Out-Null
            Move-Item -Path $inner -Destination $latestDir
            Write-Ok "已解压到 $latestDir"
        }
        finally {
            if (Test-Path $tmpCmd) { Remove-Item $tmpCmd -Recurse -Force -ErrorAction SilentlyContinue }
            if (Test-Path $cmdZip) { Remove-Item $cmdZip -Force -ErrorAction SilentlyContinue }
        }
    }

    if (-not (Test-Path $sdkManagerBat)) {
        Stop-Step "未找到 sdkmanager.bat：$sdkManagerBat" '请手动解压 cmdline-tools 到该目录，确保结构为 cmdline-tools\latest\bin\sdkmanager.bat。'
    }

    # -----------------------------------------------------------------------
    Write-Step '配置 Android 环境变量'

    Set-UserEnv -Name 'ANDROID_HOME' -Value $AndroidSdkRoot
    Set-UserEnv -Name 'ANDROID_SDK_ROOT' -Value $AndroidSdkRoot
    Add-UserPath -Dir (Join-Path $AndroidSdkRoot 'platform-tools')
    Add-UserPath -Dir (Join-Path $AndroidSdkRoot 'cmdline-tools\latest\bin')
    Add-UserPath -Dir (Join-Path $AndroidSdkRoot 'emulator')

    # -----------------------------------------------------------------------
    Write-Step '用 sdkmanager 安装 SDK 组件（较慢，请耐心等待）'

    $sdkPackages = @(
        'platform-tools',
        "platforms;android-$AndroidApiLevel",
        "build-tools;$BuildToolsVersion",
        'emulator',
        $SystemImage
    )

    # sdkmanager 需要 JAVA_HOME 指向 JDK 17+；若缺失直接提示
    if (-not $env:JAVA_HOME) {
        Write-Warn 'JAVA_HOME 未设置，sdkmanager 可能无法启动。'
    }

    foreach ($pkg in $sdkPackages) {
        Write-Info "安装 $pkg ..."
        # sdkmanager 在管道输入下会读取许可确认，这里统一喂 y
        $answers = ("y`n" * 20)
        $answers | & $sdkManagerBat --sdk_root="$AndroidSdkRoot" $pkg 2>&1 | ForEach-Object {
            $line = "$_"
            if ($line -match 'Warning|Error|error|Fail|Exception') { Write-Host "    $line" -ForegroundColor DarkYellow }
        }
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "$pkg 安装返回码 $LASTEXITCODE（可能是已安装或网络问题）"
        }
        else {
            Write-Ok "$pkg 安装完成"
        }
    }

    # -----------------------------------------------------------------------
    Write-Step '接受 Android SDK 许可协议'

    $licenseAnswers = ("y`n" * 60)
    $licenseAnswers | & $sdkManagerBat --sdk_root="$AndroidSdkRoot" --licenses 2>&1 | Out-Null
    Write-Ok '许可协议处理完毕（已全部接受）'

    # -----------------------------------------------------------------------
    Write-Step '让 Flutter 指向 Android SDK'

    & $flutterExe config --android-sdk $AndroidSdkRoot 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Ok "flutter config --android-sdk $AndroidSdkRoot" }
    else { Write-Warn "flutter config 返回码 $LASTEXITCODE" }
}
else {
    Write-Step '跳过 Android SDK（-SkipAndroidSdk）'
    Write-Skip '按参数要求跳过 Android SDK 安装'
}

# ---------------------------------------------------------------------------
Write-Step '验证：flutter --version / flutter doctor'

& $flutterExe --version 2>&1 | ForEach-Object { Write-Host "  $_" }
if ($LASTEXITCODE -ne 0) { Write-Warn "flutter --version 返回码 $LASTEXITCODE" }

Write-Info '首次运行会下载 Dart SDK 与依赖，可能需要几分钟...'
& $flutterExe doctor -v 2>&1 | ForEach-Object { Write-Host "  $_" }

# ---------------------------------------------------------------------------
if (-not $SkipApkCheck) {
    Write-Step '验证：生成一个示例项目并打 Debug APK'

    $demoDir = Join-Path ([System.IO.Path]::GetTempPath()) 'kaclean_env_check'
    if (Test-Path $demoDir) { Remove-Item $demoDir -Recurse -Force }

    & $flutterExe create --platforms=android --org com.example --project-name kaclean $demoDir 2>&1 |
        Where-Object { $_ -match 'All done|Creating|error|Error|failed' } | ForEach-Object { Write-Host "  $_" }

    if (Test-Path (Join-Path $demoDir 'android')) {
        Write-Ok '示例项目创建成功'
        Push-Location $demoDir
        try {
            & $flutterExe build apk --debug 2>&1 |
                Where-Object { $_ -match 'Built|Error|error|FAILURE|Running Gradle' } | ForEach-Object { Write-Host "  $_" }
            $apk = Join-Path $demoDir 'build\app\outputs\flutter-apk\app-debug.apk'
            if (Test-Path $apk) {
                Write-Ok ("Debug APK 生成成功：{0}（{1:N1} MB）" -f $apk, ((Get-Item $apk).Length / 1MB))
            }
            else {
                Write-Warn '未生成 APK，请查看上方 Gradle 输出'
            }
        }
        finally { Pop-Location }
    }
    else {
        Write-Warn '示例项目创建失败，跳过 APK 验证'
    }
}

# ---------------------------------------------------------------------------
Write-Step '完成'

Write-Host ''
Write-Host ("  总耗时：{0:mm\:ss}" -f ((Get-Date) - $script:StartTime)) -ForegroundColor Green
Write-Host ''
Write-Host '  环境变量最终值（用户级）：' -ForegroundColor White
foreach ($n in @('JAVA_HOME', 'ANDROID_HOME', 'ANDROID_SDK_ROOT', 'PUB_HOSTED_URL', 'FLUTTER_STORAGE_BASE_URL')) {
    $v = [Environment]::GetEnvironmentVariable($n, 'User')
    if ($v) { Write-Host ("    {0} = {1}" -f $n, $v) -ForegroundColor Gray }
}
Write-Host ''
Write-Host '  用户级 PATH 内容：' -ForegroundColor White
([Environment]::GetEnvironmentVariable('Path', 'User') -split ';') |
    Where-Object { $_ } | ForEach-Object { Write-Host "    $_" -ForegroundColor Gray }

Write-Host ''
Write-Host '  后续仍需手动完成：' -ForegroundColor Yellow
Write-Host '    1. 关闭并重新打开终端（或重启 VS Code），让 PATH 生效'
Write-Host '    2. 在 VS Code 安装扩展：Flutter、Dart'
Write-Host '    3. 创建模拟器：Android Studio 的 Device Manager，或命令行 avdmanager'
Write-Host '    4. 或用真机：开发者选项 → USB 调试 → 数据线连接后 flutter devices 确认'
