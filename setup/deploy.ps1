param(
    [switch]$Build,
    [switch]$ApkOnly,
    [switch]$WebOnly,
    [switch]$DryRun,
    [string]$ConfigPath = "$PSScriptRoot\deploy.local.json"
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot

if (-not (Test-Path $ConfigPath)) {
    Write-Error "未找到本地部署配置：$ConfigPath`n请先复制 setup\deploy.example.json 为 setup\deploy.local.json 并填写你的服务器目录。"
}

$cfg = Get-Content -Path $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$sshHost = $cfg.sshHost
$remoteSiteDir = ($cfg.remoteSiteDir).TrimEnd('/')
$apkPrefix = if ($cfg.apkPrefix) { $cfg.apkPrefix } else { "FanPian" }
$apkRel = if ($cfg.apkPath) { $cfg.apkPath } else { "app/build/app/outputs/flutter-apk/app-release.apk" }
$apkFull = if ([System.IO.Path]::IsPathRooted($apkRel)) { $apkRel } else { Join-Path $RepoRoot $apkRel }
$localWebDir = if ($cfg.localWebDir) {
    if ([System.IO.Path]::IsPathRooted($cfg.localWebDir)) { $cfg.localWebDir } else { Join-Path $RepoRoot $cfg.localWebDir }
} else { "" }

if (-not $sshHost -or -not $remoteSiteDir) {
    Write-Error "deploy.local.json 缺少 sshHost 或 remoteSiteDir 配置。"
}

$doApk = -not $WebOnly
$doWeb = (-not $ApkOnly) -and ($localWebDir -ne "")
if ($WebOnly -and -not $localWebDir) {
    Write-Error "指定了 -WebOnly，但 deploy.local.json 中的 localWebDir 为空。"
}

# 读取 pubspec.yaml 版本号（例如 1.0.12+13 -> semVer=1.0.12）
$pubspec = Get-Content -Path (Join-Path $RepoRoot "app\pubspec.yaml") -Raw -Encoding UTF8
$verMatch = [regex]::Match($pubspec, '(?m)^version:\s*([^\s#]+)')
$fullVersion = if ($verMatch.Success) { $verMatch.Groups[1].Value.Trim() } else { "1.0.0" }
$semVer = ($fullVersion -split '\+')[0]
$apkFileName = "$apkPrefix-$semVer.apk"

if ($doApk -and $Build) {
    Write-Host "==> 正在打包 64 位 Release APK (v$fullVersion)..." -ForegroundColor Cyan
    if (-not $DryRun) {
        Push-Location (Join-Path $RepoRoot "app")
        try {
            $flutter = if (Test-Path "E:\develop\flutter\bin\flutter.bat") { "E:\develop\flutter\bin\flutter.bat" } else { "flutter" }
            & $flutter build apk --release --target-platform android-arm64
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        } finally {
            Pop-Location
        }
    }
}

$sha256 = ""
$sizeBytes = 0L
$sizeLabel = ""
if ($doApk) {
    if (-not (Test-Path $apkFull)) {
        Write-Error "找不到 APK 文件：$apkFull（可加 -Build 参数自动打包）"
    }
    $fileInfo = Get-Item $apkFull
    $sha256 = (Get-FileHash -Path $apkFull -Algorithm SHA256).Hash.ToLower()
    $sizeBytes = $fileInfo.Length
    $sizeLabel = "{0:F1} MB" -f ($sizeBytes / 1MB)
    Write-Host "==> [APK] $apkFull (v$semVer, $sizeLabel)" -ForegroundColor Green
    Write-Host "    SHA256：$sha256"
    Write-Host "    目标：${sshHost}:${remoteSiteDir}/${apkFileName}"
}

# 若同时部署前端且存在 web/index.html，在发 APK 时自动同步下载链接、版本号、体积与 SHA-256
$webIndex = if ($localWebDir) { Join-Path $localWebDir "index.html" } else { "" }
if ($doApk -and $doWeb -and (Test-Path $webIndex)) {
    Write-Host "==> 同步更新前端下载页版本号、体积与 SHA-256..." -ForegroundColor Cyan
    if (-not $DryRun) {
        $html = [System.IO.File]::ReadAllText($webIndex, [System.Text.Encoding]::UTF8)
        $html = [regex]::Replace($html, "\./$([regex]::Escape($apkPrefix))-[0-9]+\.[0-9]+\.[0-9]+\.apk", "./$apkFileName")
        $html = [regex]::Replace($html, 'v[0-9]+\.[0-9]+\.[0-9]+(\s*&nbsp;\s*\u00B7\s*&nbsp;\s*)[0-9]+(?:\.[0-9]+)?\s*MB', "v$semVer`${1}$sizeLabel")
        $html = [regex]::Replace($html, '(SHA-256<br>)[0-9a-fA-F]{64}', "`${1}$sha256")
        [System.IO.File]::WriteAllText($webIndex, $html, (New-Object System.Text.UTF8Encoding($false)))
    }
}

if ($doWeb) {
    if (-not (Test-Path $localWebDir)) {
        Write-Error "找不到本地前端目录：$localWebDir"
    }
    Write-Host "==> [WEB] $localWebDir -> ${sshHost}:${remoteSiteDir}" -ForegroundColor Green
}

if ($DryRun) {
    Write-Host "[DryRun] 跳过实际上传。" -ForegroundColor Yellow
    exit 0
}

Write-Host "==> 检查 SSH 免密连接 ($sshHost)..." -ForegroundColor Cyan
& ssh -o BatchMode=yes -o ConnectTimeout=10 $sshHost "mkdir -p '$remoteSiteDir' && test -w '$remoteSiteDir'"
if ($LASTEXITCODE -ne 0) {
    Write-Error "SSH 免密连接失败或目录不可写。请确认公钥有效且 deploy 用户对 $remoteSiteDir 有写权限。"
}

if ($doApk) {
    $remoteTmp = "$remoteSiteDir/.$apkFileName.uploading"
    $remoteApk = "$remoteSiteDir/$apkFileName"
    Write-Host "==> 上传 APK（临时文件原子替换）..." -ForegroundColor Cyan
    & scp -o BatchMode=yes "$apkFull" "${sshHost}:${remoteTmp}"
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    & ssh -o BatchMode=yes $sshHost "mv -f '$remoteTmp' '$remoteApk' && chmod 644 '$remoteApk'"
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

if ($doWeb) {
    Write-Host "==> 同步前端静态文件..." -ForegroundColor Cyan
    $tarLocal = Join-Path $env:TEMP "fanpian-web-upload.tar.gz"
    if (Test-Path $tarLocal) { Remove-Item $tarLocal -Force }
    # 官网可独立使用 Git 管理，仓库元数据和本地配置不能进入公开目录。
    & tar -czf "$tarLocal" --exclude="*.apk" --exclude=".git" --exclude=".gitignore" --exclude=".env*" -C "$localWebDir" .
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    $remoteTar = "$remoteSiteDir/.web-upload.tar.gz"
    try {
        & scp -o BatchMode=yes "$tarLocal" "${sshHost}:${remoteTar}"
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        & ssh -o BatchMode=yes $sshHost "tar -xzf '$remoteTar' -C '$remoteSiteDir' && rm -f '$remoteTar' && chmod -R a+rX '$remoteSiteDir'"
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    } finally {
        Remove-Item $tarLocal -Force -ErrorAction SilentlyContinue
    }
}

if ($cfg.postCommand) {
    Write-Host "==> 执行发布后命令..." -ForegroundColor Cyan
    & ssh -o BatchMode=yes $sshHost $cfg.postCommand
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

Write-Host "==> 发布成功！" -ForegroundColor Green
if ($doApk) {
    Write-Host "    安装包：$remoteSiteDir/$apkFileName ($sizeLabel)"
}
if ($doWeb) {
    Write-Host "    前端页：$remoteSiteDir/index.html"
}
