#!/usr/bin/env bash
# iA-Music 打包入口（Android V8 单 ABI 交付标准；docs/ARCHITECTURE.md「构建链」）。
# 用法：bash packaging/build.sh
# 产物：dist/iA-Music-v8-<版本>.apk（+ .sha256 校验）
set -euo pipefail

cd "$(dirname "$0")/.."

line=$(grep -E '^version:\s*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+' pubspec.yaml | head -n 1 || true)
if [[ -z "$line" ]]; then
  echo "pubspec.yaml 缺少 version 字段" >&2
  exit 1
fi

ver="${line#version:}"
ver="${ver//[[:space:]]/}"
version_name="${ver%%+*}"
build_no="${ver##*+}"

echo "版本: v${version_name} (build ${build_no} -> versionCode ${build_no})"

flutter build apk --release --target-platform android-arm64

src="build/app/outputs/flutter-apk/app-release.apk"
if [[ ! -f "$src" ]]; then
  echo "未找到构建产物：$src" >&2
  exit 1
fi

mkdir -p dist
name="iA-Music-v8-${version_name}.apk"
out="dist/${name}"
cp -f "$src" "$out"

hash=$(sha256sum "$out" | awk '{print $1}')
echo "${hash}  ${name}" > "${out}.sha256"

size_mb=$(awk -v b="$(wc -c < "$out")" 'BEGIN { printf "%.1f", b / 1048576 }')
echo ""
echo "产物: ${out} (${size_mb} MB)"
echo "SHA-256: ${hash}"
