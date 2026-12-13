#!/usr/bin/env bash
#
# configure-ios-carplay.sh — 生成带 CarPlay 的 Info.plist 和 entitlements。
#
# 参考 Coda 的 Scripts/configure-ios.sh --carplay：仓库里签入的是“干净”的
# base 文件，CarPlay 变体在构建前由脚本从 base 派生到 Generated/，不改工程文件。
#
# CarPlay 是受限能力：com.apple.developer.carplay-audio 只能由 Apple 按 App ID
# 单独审批。用未审批的 App ID 带这条 entitlement 正式签名会失败：
#   "Entitlement com.apple.developer.carplay-audio not found and could not be
#    included in profile."
# 所以默认构建不带它；需要时显式打开。
#
# 用法：
#   scripts/configure-ios-carplay.sh --carplay     # 生成 CarPlay 变体
#   scripts/configure-ios-carplay.sh               # 回到默认（删除 Generated/）
#
# 生成物：
#   MyMusic/Resources/Generated/Info-CarPlay.plist
#   MyMusic/Resources/Generated/MyMusic-CarPlay.entitlements
#
# 构建时把这两个文件喂给 xcodebuild：
#   INFOPLIST_FILE=MyMusic/Resources/Generated/Info-CarPlay.plist
#   CODE_SIGN_ENTITLEMENTS=MyMusic/Resources/Generated/MyMusic-CarPlay.entitlements

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BASE_INFOPLIST="$REPO_ROOT/MyMusic/Resources/Info.plist"
BASE_ENTITLEMENTS="$REPO_ROOT/MyMusic/Resources/MyMusic.entitlements"
GENERATED_DIR="$REPO_ROOT/MyMusic/Resources/Generated"
CARPLAY_INFOPLIST="$GENERATED_DIR/Info-CarPlay.plist"
CARPLAY_ENTITLEMENTS="$GENERATED_DIR/MyMusic-CarPlay.entitlements"

CARPLAY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --carplay) CARPLAY=1 ;;
    --no-carplay) CARPLAY=0 ;;
    -h|--help) sed -n '2,26p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "error: unknown argument '$1'" >&2; exit 2 ;;
  esac
  shift
done

if [ "$CARPLAY" -eq 0 ]; then
  rm -rf "$GENERATED_DIR"
  echo "✅ 已切回默认构建（CarPlay 关闭，不带受限 entitlement）"
  exit 0
fi

mkdir -p "$GENERATED_DIR"

# 每次运行都从 base 重新派生，避免 Generated/ 里的旧内容和 base 漂移。
python3 - "$BASE_INFOPLIST" "$BASE_ENTITLEMENTS" "$CARPLAY_INFOPLIST" "$CARPLAY_ENTITLEMENTS" <<'PY'
import plistlib
import sys

base_info, base_ent, out_info, out_ent = sys.argv[1:5]

with open(base_info, "rb") as handle:
    info = plistlib.load(handle)

# 1) Info.plist：声明支持 CarPlay，并注册 CarPlay 模板场景。
#    delegate 在 App 主 target 里，类名必须带模块前缀，$(PRODUCT_MODULE_NAME)
#    由 Info.plist 预处理阶段展开。
info["UISupportsCarPlay"] = True
info["UIApplicationSceneManifest"] = {
    "UIApplicationSupportsMultipleScenes": True,
    "UISceneConfigurations": {
        "CPTemplateApplicationSceneSessionRoleApplication": [
            {
                "UISceneConfigurationName": "CarPlay",
                "UISceneClassName": "CPTemplateApplicationScene",
                "UISceneDelegateClassName": "$(PRODUCT_MODULE_NAME).CarPlaySceneDelegate",
            }
        ]
    },
}

# 2) build 号 +1：CarPlay 包和普通包同版本号时，运行日志里分不清是哪一个。
base_build = info.get("CFBundleVersion", "0")
if isinstance(base_build, str) and base_build.isdigit():
    info["CFBundleVersion"] = str(int(base_build) + 1)

with open(out_info, "wb") as handle:
    plistlib.dump(info, handle, sort_keys=False)

# 3) entitlements：base 的 application-groups + CarPlay 音频能力。
#    侧载包没有 Apple 描述文件，钥匙串访问组要自己签进 entitlements；
#    少了 application-identifier / keychain-access-groups，SecItemAdd 会回
#    -34018，账号 Cookie / Token 存不进去，登录会一直失败。
with open(base_ent, "rb") as handle:
    ent = plistlib.load(handle)
ent["com.apple.developer.carplay-audio"] = True
ent["application-identifier"] = "TROLL00000.com.github.mytv.music.ios"
ent["com.apple.developer.team-identifier"] = "TROLL00000"
ent["keychain-access-groups"] = ["TROLL00000.com.github.mytv.music.ios"]

with open(out_ent, "wb") as handle:
    plistlib.dump(ent, handle, sort_keys=False)

print(f"Info.plist        -> {out_info}  (CFBundleVersion {info.get('CFBundleVersion')})")
print(f"entitlements      -> {out_ent}")
PY

cat <<'EOF'

✅ 已生成 CarPlay 变体。

真要上车机，还需要：
  1. 在 Apple Developer 后台给 App ID 打开 CarPlay (Audio) 能力（需先通过 CarPlay 申请）；
  2. 重新生成描述文件，用该描述文件签名。
未签名 + ad-hoc 签名只适合自签安装（TrollStore / 自签工具），系统不会把它当成已授权 CarPlay App。
EOF
