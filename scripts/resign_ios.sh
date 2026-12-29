#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Bitcoin Bar iOS 智能自动续签脚本
# - 默认模式：检测剩余有效期 <= 48 小时且目标 iPhone 在线（USB/Wi-Fi）时自动重签覆盖安装
# - 强制模式：传入 --force 立即执行重签覆盖安装
# ==============================================================================

PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG_FILE="${HOME}/.config/bitcoin-bar-ios/resign.env"
LOG_FILE="${HOME}/Library/Logs/bitcoin-bar-ios-resign.log"
LOCK_DIR="/tmp/bitcoin-bar-ios-resign.lock"

# 默认阈值：剩余不足 48 小时（即第 5 天起）自动尝试续签
RENEW_THRESHOLD_HOURS="${RENEW_THRESHOLD_HOURS:-48}"
FORCE_RUN="0"
if [[ "${1:-}" == "--force" ]]; then
  FORCE_RUN="1"
fi

# 防止日志无限增长（>1MB 时截断保留末尾 500 行）
mkdir -p "$(dirname "$LOG_FILE")"
if [[ -f "$LOG_FILE" ]] && [[ $(stat -f%z "$LOG_FILE" 2>/dev/null || echo 0) -gt 1048576 ]]; then
  tail -n 500 "$LOG_FILE" > "${LOG_FILE}.tmp" && mv "${LOG_FILE}.tmp" "$LOG_FILE"
fi

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG_FILE"
}

notify_mac() {
  local title="$1"
  local body="$2"
  /usr/bin/osascript -e "display notification \"${body//\"/\\\"}\" with title \"${title//\"/\\\"}\"" >/dev/null 2>&1 || true
}

# 防并发重入锁
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  log "已有续签任务正在执行，本次跳过。"
  exit 0
fi
trap 'rmdir "$LOCK_DIR" 2>/dev/null || true' EXIT

# 读取本机私有配置（UDID / Team ID）
if [[ -f "$CONFIG_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
fi

IOS_DEVICE_UDID="${IOS_DEVICE_UDID:-}"
IOS_DEVELOPMENT_TEAM="${IOS_DEVELOPMENT_TEAM:-}"
BUNDLE_ID="${BUNDLE_ID:-com.paul.bitcoin-bar-ios}"
IOS_SCHEME="${IOS_SCHEME:-BitcoinBarIOS-Pro}"
IOS_CONFIGURATION="${IOS_CONFIGURATION:-DebugPro}"

if [[ -z "$IOS_DEVICE_UDID" || -z "$IOS_DEVELOPMENT_TEAM" ]]; then
  log "错误：缺少 IOS_DEVICE_UDID 或 IOS_DEVELOPMENT_TEAM，请检查 $CONFIG_FILE"
  exit 1
fi

APP_BUNDLE="${PROJECT_DIR}/build/DerivedData/Build/Products/${IOS_CONFIGURATION}-iphoneos/BitcoinBarIOS.app"
EMBEDDED_PROFILE="${APP_BUNDLE}/embedded.mobileprovision"

# 解析本地最近一次成功安装的描述文件剩余小时数
get_remaining_hours() {
  if [[ ! -f "$EMBEDDED_PROFILE" ]]; then
    echo "-1"
    return
  fi
  local exp_iso
  exp_iso=$(security cms -D -i "$EMBEDDED_PROFILE" 2>/dev/null | awk '/<key>ExpirationDate<\/key>/{getline; gsub(/.*<date>|<\/date>.*/,""); print; exit}' || true)
  if [[ -z "$exp_iso" ]]; then
    echo "-1"
    return
  fi
  python3 - "$exp_iso" <<'PY'
import sys, datetime
s = sys.argv[1].strip()
dt = datetime.datetime.fromisoformat(s.replace("Z", "+00:00"))
now = datetime.datetime.now(datetime.timezone.utc)
hours = (dt - now).total_seconds() / 3600.0
print(f"{hours:.1f}")
PY
}

REMAINING_HOURS="$(get_remaining_hours)"
if [[ "$FORCE_RUN" != "1" ]]; then
  NEED_RENEW=$(python3 - "$REMAINING_HOURS" "$RENEW_THRESHOLD_HOURS" <<'PY'
import sys
rem = float(sys.argv[1])
th = float(sys.argv[2])
print("1" if rem <= th else "0")
PY
)
  if [[ "$NEED_RENEW" != "1" ]]; then
    log "跳过续签：当前描述文件剩余约 ${REMAINING_HOURS} 小时（阈值 <= ${RENEW_THRESHOLD_HOURS} 小时）。"
    exit 0
  fi
fi

log "触发续签检查（剩余 ${REMAINING_HOURS}h，force=${FORCE_RUN}），正在探测目标 iPhone..."

# 检测目标 iPhone 是否在线（USB 或局域网 Wi-Fi 已配对）
if ! xcrun devicectl list devices 2>/dev/null | grep -q "${IOS_DEVICE_UDID}.*available (paired)"; then
  log "目标 iPhone 当前未在线（未连同一 Wi-Fi 或未插线），等待下一周期自动重试。"
  exit 0
fi

log "检测到目标 iPhone 在线，开始清理旧描述文件缓存并重新签名构建（scheme=${IOS_SCHEME}, config=${IOS_CONFIGURATION}）..."

for dir in \
  "${HOME}/Library/Developer/Xcode/UserData/Provisioning Profiles" \
  "${HOME}/Library/MobileDevice/Provisioning Profiles"; do
  if [[ -d "$dir" ]]; then
    while IFS= read -r f; do
      [[ -n "$f" ]] && rm -f "$f"
    done < <(grep -rl "$BUNDLE_ID" "$dir" 2>/dev/null || true)
  fi
done

cd "$PROJECT_DIR"
if ! xcodebuild \
  -project BitcoinBarIOS.xcodeproj \
  -scheme "$IOS_SCHEME" \
  -configuration "$IOS_CONFIGURATION" \
  -destination "id=${IOS_DEVICE_UDID}" \
  -derivedDataPath build/DerivedData \
  DEVELOPMENT_TEAM="$IOS_DEVELOPMENT_TEAM" \
  CODE_SIGN_STYLE=Automatic \
  -allowProvisioningUpdates \
  build >>"$LOG_FILE" 2>&1; then
  log "错误：xcodebuild 重签构建失败，请查看日志 $LOG_FILE"
  notify_mac "Bitcoin Bar iOS 续签失败" "构建签名出错，请检查 Mac 联网或 Xcode 账号登录状态。"
  exit 1
fi

log "构建签名成功，正在覆盖安装到 iPhone..."
if ! xcrun devicectl device install app \
  --device "$IOS_DEVICE_UDID" \
  "$APP_BUNDLE" >>"$LOG_FILE" 2>&1; then
  log "错误：devicectl 安装失败（可能手机锁屏或网络中断），将在下次自动重试。"
  notify_mac "Bitcoin Bar iOS 续签待重试" "安装包推送未成功，请保持 iPhone 解锁并连接同一 Wi-Fi。"
  exit 1
fi

NEW_EXP=$(security cms -D -i "$EMBEDDED_PROFILE" 2>/dev/null | awk '/<key>ExpirationDate<\/key>/{getline; gsub(/.*<date>|<\/date>.*/,""); print; exit}' || echo "未知")
NEW_EXP_LOCAL=$(python3 - "$NEW_EXP" <<'PY'
import sys, datetime
try:
    dt = datetime.datetime.fromisoformat(sys.argv[1].strip().replace("Z", "+00:00"))
    print(dt.astimezone().strftime("%Y-%m-%d %H:%M"))
except Exception:
    print(sys.argv[1])
PY
)

log "自动续签并覆盖安装成功！新有效期至：${NEW_EXP_LOCAL}"
notify_mac "Bitcoin Bar iOS 续签成功" "已自动重签覆盖安装，新有效期至 ${NEW_EXP_LOCAL}"
