# iA-Music 打包入口（Android V8 单 ABI 交付标准；docs/ARCHITECTURE.md「构建链」）。
# 用法：powershell -File packaging/build.ps1
# 产物：dist/iA-Music-v8-<版本>.apk（+ .sha256 校验）
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

# 版本号以 pubspec.yaml 的 version: x.y.z+n 为准。
# V8 单 ABI 口径（批次⑦，2026-11）：非分包通用包，versionCode = buildNo
# （如 build 39 → versionCode 39；历史分包口径 abiIndex×1000+buildNo
# 随「仅 V8」决策一起废止）。
$pubspec = Get-Content -Path 'pubspec.yaml' -Raw
$m = [regex]::Match($pubspec, '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)')
if (-not $m.Success) { throw 'pubspec.yaml 缺少 version 字段' }
$versionName = $m.Groups[1].Value
$buildNo = $m.Groups[2].Value

Write-Host "版本: v$versionName (build $buildNo → versionCode $buildNo)"

# ABI 收敛在 android/app/build.gradle.kts 双保险（ndk.abiFilters +
# packaging/jniLibs.excludes），命令行只需限定 Dart AOT 目标平台——
# 不带 split（分包子口径已废止，split 会引入 abiIndex versionCode 乘数）。
flutter build apk --release --target-platform android-arm64
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$src = 'build\app\outputs\flutter-apk\app-release.apk'
if (-not (Test-Path $src)) { throw "未找到构建产物：$src" }
$outDir = 'dist'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$name = "iA-Music-v8-$versionName.apk"
$out = Join-Path $outDir $name
Copy-Item $src $out -Force

# SHA-256 校验文件（发布件完整性自证）。
$hash = (Get-FileHash -Path $out -Algorithm SHA256).Hash.ToLower()
"$hash  $name" | Set-Content -Path "$out.sha256" -Encoding ascii

$size = [math]::Round((Get-Item $out).Length / 1MB, 1)
Write-Host "`n产物: $out ($size MB)"
Write-Host "SHA-256: $hash"
