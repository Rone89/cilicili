#!/bin/zsh
set -euo pipefail

SCRIPT_PATH="${0:A}"
ROOT_DIR="$(cd "$(dirname "$SCRIPT_PATH")/.." && pwd)"
cd "$ROOT_DIR"

# Preserve caller-supplied overrides before optionally sourcing local config.
CALLER_DEVICE_UDID="${DEVICE_UDID-}"
CALLER_DEVICE_NAME="${DEVICE_NAME-}"
CALLER_BUNDLE_ID="${BUNDLE_ID-}"
CALLER_CERT_DIR="${CERT_DIR-}"
CALLER_PROFILE_PATH="${PROFILE_PATH-}"
CALLER_CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY-}"
CALLER_DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM-}"
CALLER_PROVISIONING_PROFILE_SPECIFIER="${PROVISIONING_PROFILE_SPECIFIER-}"
CALLER_CONFIGURATION="${CONFIGURATION-}"
CALLER_APP_PATH="${APP_PATH-}"
CALLER_SKIP_BUILD="${SKIP_BUILD-}"
CALLER_LAUNCH="${LAUNCH-}"

LOCAL_DEVICE_ENV_PATH="${LOCAL_DEVICE_ENV_PATH:-$ROOT_DIR/Config/LocalDeviceInstall.env}"
if [[ -f "$LOCAL_DEVICE_ENV_PATH" ]]; then
  source "$LOCAL_DEVICE_ENV_PATH"
fi

DEVICE_UDID="${CALLER_DEVICE_UDID:-${DEVICE_UDID:-}}"
DEVICE_NAME="${CALLER_DEVICE_NAME:-${DEVICE_NAME:-RCe2027}}"
BUNDLE_ID="${CALLER_BUNDLE_ID:-${BUNDLE_ID:-}}"
CERT_DIR="${CALLER_CERT_DIR:-${CERT_DIR:-$HOME/Desktop/18pm证书}}"
PROFILE_PATH="${CALLER_PROFILE_PATH:-${PROFILE_PATH:-}}"
CODE_SIGN_IDENTITY="${CALLER_CODE_SIGN_IDENTITY:-${CODE_SIGN_IDENTITY:-}}"
DEVELOPMENT_TEAM="${CALLER_DEVELOPMENT_TEAM:-${DEVELOPMENT_TEAM:-}}"
PROVISIONING_PROFILE_SPECIFIER="${CALLER_PROVISIONING_PROFILE_SPECIFIER:-${PROVISIONING_PROFILE_SPECIFIER:-}}"
CONFIGURATION="${CALLER_CONFIGURATION:-${CONFIGURATION:-Release}}"
APP_PATH="${CALLER_APP_PATH:-${APP_PATH:-}}"
SKIP_BUILD="${CALLER_SKIP_BUILD:-${SKIP_BUILD:-0}}"
LAUNCH="${CALLER_LAUNCH:-${LAUNCH:-1}}"
KEYCHAIN="${KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"

usage() {
  cat <<'EOF'
cilicili 本地真机一键构建/签名/安装脚本（复用共享 DerivedData 缓存，不修改仓库签名配置）

用法:
  make device-install
  ./scripts/install_device.sh
  DEVICE_UDID=00008160-XXXX BUNDLE_ID=com.xxx.y ./scripts/install_device.sh
  SKIP_BUILD=1 ./scripts/install_device.sh
  SKIP_BUILD=1 APP_PATH=/path/to/bili.app ./scripts/install_device.sh

常用环境变量:
  DEVICE_UDID                     目标真机 UDID（未指定时自动匹配当前在线设备与描述文件）
  DEVICE_NAME                     自动选机时优先匹配的设备名（默认: RCe2027）
  BUNDLE_ID                       覆写安装的 Bundle ID（未指定时从描述文件提取）
  CERT_DIR                        本地证书目录（默认: ~/Desktop/18pm证书）
  PROFILE_PATH                    描述文件路径（默认在 CERT_DIR 中自动查找）
  CODE_SIGN_IDENTITY              签名证书名或哈希（未指定时按 Team ID 从钥匙串自动匹配）
  DEVELOPMENT_TEAM                Team ID（未指定时从描述文件提取）
  PROVISIONING_PROFILE_SPECIFIER  描述文件 UUID（未指定时从描述文件提取）
  CONFIGURATION                   Debug 或 Release（默认: Release）
  APP_PATH                        已构建的 .app 路径（默认指向共享缓存对应产物）
  SKIP_BUILD                      设为 1 时跳过 xcodebuild，仅重签并安装现有 APP_PATH
  LAUNCH                          设为 0 时仅安装不自动拉起（默认: 1）
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

die() {
  echo "error: $*" >&2
  exit 1
}

resolve_profile_path() {
  if [[ -n "$PROFILE_PATH" ]]; then
    [[ -f "$PROFILE_PATH" ]] || die "找不到描述文件: $PROFILE_PATH"
    return
  fi
  for candidate in \
    "$CERT_DIR/profile.mobileprovision" \
    "$CERT_DIR/cert.mobileprovision"
  do
    if [[ -f "$candidate" ]]; then
      PROFILE_PATH="$candidate"
      return
    fi
  done
  local first_profile
  first_profile="$(find "$CERT_DIR" -maxdepth 1 -type f -name '*.mobileprovision' 2>/dev/null | sort | head -n 1 || true)"
  if [[ -n "$first_profile" ]]; then
    PROFILE_PATH="$first_profile"
    return
  fi
  die "未找到描述文件，请设置 PROFILE_PATH 或将 profile.mobileprovision 放到 $CERT_DIR"
}

resolve_profile_path

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cilicili-device-install.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT
PROFILE_PLIST="$TMP_DIR/profile.plist"
ENTITLEMENTS_PLIST="$TMP_DIR/entitlements.plist"

security cms -D -i "$PROFILE_PATH" > "$PROFILE_PLIST"
plutil -extract Entitlements xml1 -o "$ENTITLEMENTS_PLIST" "$PROFILE_PLIST"

PROFILE_UUID="$(plutil -extract UUID raw -o - "$PROFILE_PLIST")"
PROFILE_TEAM="$(plutil -extract TeamIdentifier.0 raw -o - "$PROFILE_PLIST")"
PROFILE_APP_ID="$(plutil -extract Entitlements.application-identifier raw -o - "$PROFILE_PLIST")"
PROFILE_BUNDLE="${PROFILE_APP_ID#*.}"

DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-$PROFILE_TEAM}"
PROVISIONING_PROFILE_SPECIFIER="${PROVISIONING_PROFILE_SPECIFIER:-$PROFILE_UUID}"
if [[ -z "$BUNDLE_ID" ]]; then
  if [[ "$PROFILE_BUNDLE" == *"*"* ]]; then
    BUNDLE_ID="cc.bili"
  else
    BUNDLE_ID="$PROFILE_BUNDLE"
  fi
fi

# Ensure Xcode can find the provisioning profile by UUID during manual build.
PROFILES_DIR="$HOME/Library/MobileDevice/Provisioning Profiles"
mkdir -p "$PROFILES_DIR"
INSTALLED_PROFILE="$PROFILES_DIR/$PROFILE_UUID.mobileprovision"
if [[ ! -f "$INSTALLED_PROFILE" ]] || ! cmp -s "$PROFILE_PATH" "$INSTALLED_PROFILE"; then
  cp "$PROFILE_PATH" "$INSTALLED_PROFILE"
fi

resolve_signing_identity() {
  if [[ -n "$CODE_SIGN_IDENTITY" ]]; then
    return
  fi
  local raw
  raw="$(security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null || true)"
  if [[ -z "$raw" ]]; then
    raw="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  fi
  CODE_SIGN_IDENTITY="$(python3 - "$DEVELOPMENT_TEAM" "$raw" <<'PY'
import re, sys
team, text = sys.argv[1], sys.argv[2]
for m in re.finditer(r'"([^"]+)"', text):
    name = m.group(1)
    if f'({team})' in name:
        print(name)
        sys.exit(0)
sys.exit(1)
PY
)" || die "钥匙串中未找到 Team $DEVELOPMENT_TEAM 的有效签名证书，请先导入 $CERT_DIR/cert.p12 或指定 CODE_SIGN_IDENTITY"
}

resolve_signing_identity

resolve_device_udid() {
  if [[ -n "$DEVICE_UDID" ]]; then
    return
  fi
  local devices_json="$TMP_DIR/devices.json"
  xcrun devicectl list devices --json-output "$devices_json" >/dev/null
  DEVICE_UDID="$(python3 - "$devices_json" "$PROFILE_PLIST" "$DEVICE_NAME" <<'PY'
import json
import plistlib
import sys

devices_path, profile_path, preferred_name = sys.argv[1:4]
devices_data = json.loads(open(devices_path, 'r', encoding='utf-8').read())
devices = devices_data.get('result', {}).get('devices', [])

provisioned = set()
with open(profile_path, 'rb') as f:
    profile = plistlib.load(f)
    for udid in profile.get('ProvisionedDevices', []) or []:
        provisioned.add(str(udid).upper())

candidates = []
for dev in devices:
    hw = dev.get('hardwareProperties', {}) or {}
    props = dev.get('deviceProperties', {}) or {}
    conn = dev.get('connectionProperties', {}) or {}
    if hw.get('platform') != 'iOS' or hw.get('reality') != 'physical':
        continue
    udid = str(hw.get('udid') or '').strip()
    if not udid:
        continue
    name = str(props.get('name') or '')
    tunnel = str(conn.get('tunnelState') or '')
    pairing = str(conn.get('pairingState') or '')
    transport = conn.get('transportType') or ''
    is_connected = (tunnel == 'connected') or (pairing == 'paired' and bool(transport) and tunnel != 'unavailable')
    name_match = preferred_name.lower() in name.lower() if preferred_name else False
    in_profile = (not provisioned) or (udid.upper() in provisioned)
    candidates.append((is_connected, in_profile, name_match, udid, name, tunnel))

candidates.sort(key=lambda item: (item[0], item[1], item[2]), reverse=True)
for item in candidates:
    if item[0] and item[1]:
        print(item[3])
        sys.exit(0)
for item in candidates:
    if item[0]:
        print(item[3])
        sys.exit(0)
if len(provisioned) == 1:
    print(next(iter(provisioned)))
    sys.exit(0)
sys.exit(1)
PY
)" || die "未检测到已连接的 iOS 真机，请解锁连接设备或通过 DEVICE_UDID=... 指定"
}

DERIVED_DATA_PATH="$(python3 "$ROOT_DIR/Scripts/build-cache.py" path)"
if [[ -z "$APP_PATH" ]]; then
  APP_PATH="$DERIVED_DATA_PATH/Build/Products/${CONFIGURATION}-iphoneos/bili.app"
fi

echo "==> cilicili 真机安装配置"
echo "    模式: $( [[ "$SKIP_BUILD" == "1" ]] && echo "仅签名安装 (SKIP_BUILD=1)" || echo "构建并安装 ($CONFIGURATION)" )"
echo "    Bundle ID: $BUNDLE_ID"
echo "    Team / Profile: $DEVELOPMENT_TEAM / $PROVISIONING_PROFILE_SPECIFIER"
echo "    证书: $CODE_SIGN_IDENTITY"
echo "    App 路径: $APP_PATH"

INSTALL_APP=""
if [[ "$SKIP_BUILD" == "1" ]]; then
  [[ -d "$APP_PATH" ]] || die "SKIP_BUILD=1 但未找到 .app: $APP_PATH"
  STAGING_DIR="$ROOT_DIR/build/device-install-staging"
  INSTALL_APP="$STAGING_DIR/bili.app"
  rm -rf "$STAGING_DIR"
  mkdir -p "$STAGING_DIR"
  ditto "$APP_PATH" "$INSTALL_APP"

  zsh "$ROOT_DIR/Scripts/remove-empty-frameworks.sh" "$INSTALL_APP"
  plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$INSTALL_APP/Info.plist"
  cp "$PROFILE_PATH" "$INSTALL_APP/embedded.mobileprovision"

  if [[ "$PROFILE_BUNDLE" == *"*"* ]]; then
    plutil -replace application-identifier -string "$DEVELOPMENT_TEAM.$BUNDLE_ID" "$ENTITLEMENTS_PLIST"
  fi

  find "$INSTALL_APP" -type d \( -name '*.framework' -o -name '*.appex' -o -name '*.app' \) -not -path "$INSTALL_APP" | while IFS= read -r nested; do
    codesign --force --sign "$CODE_SIGN_IDENTITY" --timestamp=none "$nested"
  done

  find "$INSTALL_APP" -type f \( -name '*.dylib' -o -perm +111 \) -path '*/Frameworks/*' | while IFS= read -r binary; do
    if file "$binary" | grep -q 'Mach-O'; then
      codesign --force --sign "$CODE_SIGN_IDENTITY" --timestamp=none "$binary"
    fi
  done

  codesign --force --sign "$CODE_SIGN_IDENTITY" --entitlements "$ENTITLEMENTS_PLIST" --timestamp=none "$INSTALL_APP"
else
  mkdir -p "$ROOT_DIR/build/logs"
  BUILD_LOG="$ROOT_DIR/build/logs/device-install-${CONFIGURATION}-$(date +%Y%m%d-%H%M%S).log"
  echo "    构建日志: $BUILD_LOG"
  python3 "$ROOT_DIR/Scripts/build-cache.py" run -- \
    xcodebuild build \
    -project "$ROOT_DIR/bili.xcodeproj" \
    -scheme bili \
    -configuration "$CONFIGURATION" \
    -destination 'generic/platform=iOS' \
    CODE_SIGN_STYLE=Manual \
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
    CODE_SIGN_IDENTITY="$CODE_SIGN_IDENTITY" \
    PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
    PROVISIONING_PROFILE_SPECIFIER="$PROVISIONING_PROFILE_SPECIFIER" \
    > "$BUILD_LOG" 2>&1 || {
      grep -E "error:|BUILD FAILED" "$BUILD_LOG" | tail -n 30 >&2 || true
      die "xcodebuild 构建失败，详见 $BUILD_LOG"
    }
  grep -E "BUILD SUCCEEDED" "$BUILD_LOG" | tail -n 1

  [[ -d "$APP_PATH" ]] || die "构建完成但未找到产物: $APP_PATH"
  INSTALL_APP="$APP_PATH"
  REMOVE_OUT="$(zsh "$ROOT_DIR/Scripts/remove-empty-frameworks.sh" "$INSTALL_APP")"
  echo "$REMOVE_OUT"
  if [[ "$REMOVE_OUT" != *"Removed 0 empty framework"* ]]; then
    codesign --force --sign "$CODE_SIGN_IDENTITY" --entitlements "$ENTITLEMENTS_PLIST" --timestamp=none "$INSTALL_APP"
  fi
fi

codesign --verify --deep --strict "$INSTALL_APP"
ACTUAL_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INSTALL_APP/Info.plist")"
ACTUAL_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INSTALL_APP/Info.plist")"
ACTUAL_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INSTALL_APP/Info.plist")"
APP_SHA256="$(shasum -a 256 "$INSTALL_APP/bili" | awk '{print $1}')"

echo "==> 签名校验通过"
echo "    版本: $ACTUAL_VERSION ($ACTUAL_BUILD) · Bundle ID: $ACTUAL_BUNDLE_ID"
echo "    SHA-256: $APP_SHA256"

resolve_device_udid
echo "==> 正在安装到真机: $DEVICE_UDID"
xcrun devicectl device install app --device "$DEVICE_UDID" "$INSTALL_APP" --timeout 180

if [[ "$LAUNCH" != "0" ]]; then
  echo "==> 正在拉起应用: $ACTUAL_BUNDLE_ID"
  xcrun devicectl device process launch --device "$DEVICE_UDID" --terminate-existing "$ACTUAL_BUNDLE_ID"
fi
