#!/bin/zsh
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"

MAIN_REPO_DIR="${MAIN_REPO_DIR:-/Users/rayc/Desktop/ccswift}"
TARGET_WORKTREE="${TARGET_WORKTREE:-}"
DRY_RUN="${DRY_RUN:-0}"
NO_BUMP="${NO_BUMP:-0}"
SKIP_BUILD="${SKIP_BUILD:-0}"
INTERACTIVE_PAUSE="${INTERACTIVE_PAUSE:-0}"
SEND_NOTIFICATION="${SEND_NOTIFICATION:-0}"
CERT_DIR="${CERT_DIR:-$HOME/Desktop/18pm证书}"
LOCK_FILE="/tmp/cilicili-device-installer.lock"

usage() {
  cat <<'EOF'
cilicili 最新版本一键真机编译、签名与安装脚本

用法:
  install_latest_device.sh [--dry-run] [--skip-build] [--no-bump]

环境变量:
  MAIN_REPO_DIR       主仓库路径（默认: /Users/rayc/Desktop/ccswift）
  TARGET_WORKTREE     显式指定 worktree 路径（默认自动选择最新活跃版本）
  DRY_RUN=1           仅检测并打印选中的版本与将执行的命令，不改文件、不编译
  SKIP_BUILD=1        跳过编译与版本号递增，直接重签并安装现有产物
  NO_BUMP=1           编译但不递增 CURRENT_PROJECT_VERSION
  INTERACTIVE_PAUSE=1 结束后等待按回车再退出（桌面 .app 模式默认开启）
  SEND_NOTIFICATION=1 结束后发送 macOS 系统通知并播放提示音
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --skip-build)
      SKIP_BUILD=1
      shift
      ;;
    --no-bump)
      NO_BUMP=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

pause_if_needed() {
  if [[ "$INTERACTIVE_PAUSE" == "1" ]]; then
    echo
    read -r "reply?按回车关闭窗口..."
  fi
}

notify_result() {
  local title="$1"
  local message="$2"
  local sound="$3"
  if [[ "$SEND_NOTIFICATION" == "1" ]]; then
    osascript - "$title" "$message" <<'APPLESCRIPT' >/dev/null 2>&1 || true
on run argv
  display notification (item 2 of argv) with title (item 1 of argv)
end run
APPLESCRIPT
    if [[ -f "$sound" ]]; then
      afplay "$sound" >/dev/null 2>&1 &
    fi
  fi
}

LOCK_ACQUIRED=0
cleanup() {
  if [[ "$LOCK_ACQUIRED" == "1" ]]; then
    rm -f "$LOCK_FILE"
  fi
}
trap cleanup EXIT

if [[ "$DRY_RUN" != "1" ]]; then
  if [[ -f "$LOCK_FILE" ]]; then
    OLD_PID="$(cat "$LOCK_FILE" 2>/dev/null || true)"
    if [[ -n "$OLD_PID" ]] && kill -0 "$OLD_PID" 2>/dev/null; then
      echo "error: 已有真机安装任务正在运行 (PID: $OLD_PID)，请等待其完成。" >&2
      notify_result "cilicili 真机安装" "已有安装任务正在运行 (PID: $OLD_PID)" "/System/Library/Sounds/Basso.aiff"
      pause_if_needed
      exit 1
    fi
  fi
  echo "$$" > "$LOCK_FILE"
  LOCK_ACQUIRED=1
fi

echo "=========================================="
echo "  cilicili 最新版本真机签名安装"
echo "=========================================="
echo "主仓库: $MAIN_REPO_DIR"
echo "证书目录: $CERT_DIR"
echo

if [[ ! -d "$CERT_DIR" ]]; then
  echo "error: 未找到证书目录: $CERT_DIR" >&2
  notify_result "cilicili 真机安装失败" "未找到证书目录: $CERT_DIR" "/System/Library/Sounds/Basso.aiff"
  pause_if_needed
  exit 1
fi

SELECTION_JSON="$(python3 - "$MAIN_REPO_DIR" "$TARGET_WORKTREE" <<'PY'
import json
import os
import re
import subprocess
import sys

main_repo = os.path.abspath(sys.argv[1])
forced_worktree = os.path.abspath(sys.argv[2]) if sys.argv[2].strip() else ""

def run_git(repo, args):
    try:
        res = subprocess.run(
            ["git", "-C", repo, *args],
            capture_output=True,
            text=True,
            check=True,
        )
        return res.stdout
    except Exception:
        return ""

worktrees = []
if forced_worktree:
    worktrees = [forced_worktree]
else:
    porcelain = run_git(main_repo, ["worktree", "list", "--porcelain"])
    for line in porcelain.splitlines():
        if line.startswith("worktree "):
            worktrees.append(os.path.abspath(line[len("worktree "):].strip()))
    if not worktrees and os.path.isdir(main_repo):
        worktrees = [main_repo]

# Deduplicate while preserving order
seen = set()
unique_worktrees = []
for wt in worktrees:
    if wt not in seen:
        seen.add(wt)
        unique_worktrees.append(wt)

def parse_pbxproj_versions(pbx_path):
    text = open(pbx_path, "r", encoding="utf-8", errors="ignore").read()
    builds = [int(m.group(1)) for m in re.finditer(r"CURRENT_PROJECT_VERSION\s*=\s*(\d+)\s*;", text)]
    marketings = [m.group(1).strip('"') for m in re.finditer(r"MARKETING_VERSION\s*=\s*([^;\n]+)\s*;", text)]
    build_num = max(builds) if builds else 0
    marketing = marketings[0] if marketings else "?"
    return marketing, build_num, len(builds)

watched_prefixes = ("bili/", "biliTests/", "biliUITests/", "Config/", "bili.xcodeproj/", "Scripts/", "scripts/")

candidates = []
for wt in unique_worktrees:
    if not os.path.isdir(wt):
        continue
    pbx_path = os.path.join(wt, "bili.xcodeproj", "project.pbxproj")
    if not os.path.isfile(pbx_path):
        continue
    installer_path = None
    for rel in ("scripts/install_device.sh", "Scripts/install_device.sh"):
        cand = os.path.join(wt, rel)
        if os.path.isfile(cand):
            installer_path = cand
            break
    if not installer_path:
        continue

    branch = run_git(wt, ["rev-parse", "--abbrev-ref", "HEAD"]).strip() or "HEAD"
    short_sha = run_git(wt, ["rev-parse", "--short", "HEAD"]).strip() or "-"
    commit_ts_raw = run_git(wt, ["log", "-1", "--format=%ct"]).strip()
    commit_ts = int(commit_ts_raw) if commit_ts_raw.isdigit() else 0
    commit_subject = run_git(wt, ["log", "-1", "--format=%s"]).strip()

    status_out = run_git(wt, ["status", "--porcelain"])
    dirty_mtime = 0
    dirty_count = 0
    for line in status_out.splitlines():
        if len(line) < 4:
            continue
        rel_path = line[3:].strip()
        if " -> " in rel_path:
            rel_path = rel_path.split(" -> ", 1)[1].strip()
        if not rel_path.startswith(watched_prefixes):
            continue
        dirty_count += 1
        full_p = os.path.join(wt, rel_path)
        if os.path.exists(full_p):
            dirty_mtime = max(dirty_mtime, int(os.path.getmtime(full_p)))

    marketing, build_num, build_count = parse_pbxproj_versions(pbx_path)
    activity_ts = max(commit_ts, dirty_mtime)
    candidates.append({
        "path": wt,
        "branch": branch,
        "short_sha": short_sha,
        "commit_ts": commit_ts,
        "dirty_mtime": dirty_mtime,
        "dirty_count": dirty_count,
        "activity_ts": activity_ts,
        "marketing": marketing,
        "build": build_num,
        "build_count": build_count,
        "installer": installer_path,
        "pbxproj": pbx_path,
        "subject": commit_subject,
    })

candidates.sort(key=lambda c: (c["activity_ts"], c["build"], c["commit_ts"]), reverse=True)
print(json.dumps({"candidates": candidates}, ensure_ascii=False))
PY
)"

SELECTED_ENV="$(python3 - "$SELECTION_JSON" <<'PY'
import datetime
import json
import shlex
import sys

data = json.loads(sys.argv[1])
candidates = data.get("candidates", [])
if not candidates:
    sys.stderr.write("error: 未找到包含 bili.xcodeproj 与 install_device.sh 的有效工作树\n")
    sys.exit(1)

selected = candidates[0]
sys.stderr.write("已扫描到的本地工作树:\n")
for idx, c in enumerate(candidates):
    mark = "★" if idx == 0 else " "
    ts_str = datetime.datetime.fromtimestamp(c["activity_ts"]).strftime("%Y-%m-%d %H:%M:%S") if c["activity_ts"] else "-"
    dirty_str = f" · 未提交修改:{c['dirty_count']}" if c["dirty_count"] else ""
    sys.stderr.write(
        f"  {mark} [{c['branch']}] {c['marketing']} ({c['build']}) · {c['short_sha']} · {ts_str}{dirty_str}\n"
        f"    路径: {c['path']}\n"
    )

for key in ("path", "branch", "short_sha", "marketing", "build", "build_count", "installer", "pbxproj", "subject"):
    print(f"SEL_{key.upper()}={shlex.quote(str(selected[key]))}")
PY
)"

eval "$SELECTED_ENV"

NEXT_BUILD="$SEL_BUILD"
if [[ "$SKIP_BUILD" != "1" && "$NO_BUMP" != "1" ]]; then
  NEXT_BUILD=$((SEL_BUILD + 1))
fi

echo
echo "已选中最新工作树:"
echo "  路径: $SEL_PATH"
echo "  分支: $SEL_BRANCH ($SEL_SHORT_SHA)"
echo "  提交: $SEL_SUBJECT"
echo "  版本: $SEL_MARKETING ($SEL_BUILD) -> 将安装: $SEL_MARKETING ($NEXT_BUILD)"
echo

if [[ "$DRY_RUN" == "1" ]]; then
  echo "[DRY-RUN] 未修改版本号，未启动构建。"
  if [[ "$SKIP_BUILD" == "1" ]]; then
    echo "[DRY-RUN] 实际将执行: cd $SEL_PATH && SKIP_BUILD=1 CERT_DIR=$CERT_DIR $SEL_INSTALLER"
  else
    echo "[DRY-RUN] 实际将递增 6 处 CURRENT_PROJECT_VERSION ($SEL_BUILD -> $NEXT_BUILD) 后执行:"
    echo "          cd $SEL_PATH && CERT_DIR=$CERT_DIR $SEL_INSTALLER"
  fi
  pause_if_needed
  exit 0
fi

if [[ "$SKIP_BUILD" != "1" && "$NO_BUMP" != "1" ]]; then
  echo "==> 递增 CURRENT_PROJECT_VERSION: $SEL_BUILD -> $NEXT_BUILD"
  python3 - "$SEL_PBXPROJ" "$SEL_BUILD" "$NEXT_BUILD" <<'PY'
import re
import sys

pbx_path, old_ver, new_ver = sys.argv[1], sys.argv[2], sys.argv[3]
content = open(pbx_path, "r", encoding="utf-8").read()
pattern = re.compile(r"(CURRENT_PROJECT_VERSION\s*=\s*)" + re.escape(old_ver) + r"(\s*;)")
updated, count = pattern.subn(rf"\g<1>{new_ver}\g<2>", content)
if count != 6:
    sys.stderr.write(f"error: 预期更新 6 处 CURRENT_PROJECT_VERSION = {old_ver}，实际匹配到 {count} 处，已中止。\n")
    sys.exit(1)
open(pbx_path, "w", encoding="utf-8").write(updated)
print(f"    已同步更新 {count} 处 target 构建号为 {new_ver}")
PY
fi

cd "$SEL_PATH"
set +e
SKIP_BUILD="$SKIP_BUILD" CERT_DIR="$CERT_DIR" "$SEL_INSTALLER"
INSTALL_EXIT=$?
set -e

echo
if (( INSTALL_EXIT == 0 )); then
  echo "✅ 安装成功: cilicili $SEL_MARKETING ($NEXT_BUILD)"
  echo "   工作树: $SEL_PATH ($SEL_BRANCH · $SEL_SHORT_SHA)"
  notify_result "cilicili 真机安装成功" "$SEL_MARKETING ($NEXT_BUILD) 已安装并启动" "/System/Library/Sounds/Glass.aiff"
else
  echo "❌ 安装失败 (退出码: $INSTALL_EXIT)" >&2
  echo "   请检查：1) iPhone 是否已解锁并连接；2) ~/Desktop/18pm证书 是否完整；3) 上方构建/安装日志。" >&2
  notify_result "cilicili 真机安装失败" "退出码 $INSTALL_EXIT，请查看终端日志" "/System/Library/Sounds/Basso.aiff"
fi

pause_if_needed
exit "$INSTALL_EXIT"
