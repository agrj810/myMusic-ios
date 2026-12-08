#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "需要在 macOS 上安装 XcodeGen：brew install xcodegen" >&2
  echo "当前仓库的 project.yml 是工程配置的唯一来源；完整移植新增 Swift 文件后必须重新生成。" >&2
  exit 1
fi

xcodegen generate --spec project.yml
echo "MyMusic.xcodeproj 已由 project.yml 重新生成"
