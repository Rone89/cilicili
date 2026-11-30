#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
ROOT="${SCRIPT_DIR:h}"
cd "$ROOT"

SIMULATOR_ID="${CILICILI_SIMULATOR_ID:-F0B4287D-8633-4CC1-B7C2-0A37F353FE7C}"
MODE="quick"
CUSTOM_SUITES=()

QUICK_SUITES=(
  "PlaybackCDNRoutingAndThroughputTests"
  "PlaybackCDNSettingsProbeTests"
  "PlaybackCDNStickyRecommendationTests"
  "HLSCDNNetworkIsolationTests"
  "PlaybackNetworkSessionLifetimeTests"
  "DashStreamDispatcherTests"
  "HomeFeedSnapshotStorageTests"
  "FeedChromeTitleStateTests"
  "ResourceLoadingExperimentTests"
  "ResourceLoadingServicesTests"
  "BiliAPIClientRequestContractTests"
  "PlayerFormalPlaybackConfigurationTests"
)

usage() {
  cat <<'EOF'
cilicili Mac 端一键单元测试脚本（复用共享 Xcode-27 DerivedData 缓存与 iPhone 18 Pro Max 模拟器）

用法:
  Scripts/run-unit-tests.sh                 # 默认 --quick：跑 12 组核心回归套件（约 350+ 用例）
  Scripts/run-unit-tests.sh --quick         # 同上
  Scripts/run-unit-tests.sh --all           # 运行全量 biliTests
  Scripts/run-unit-tests.sh --suite <Name>  # 仅运行指定测试类或用例（可重复传入）
  Scripts/run-unit-tests.sh --help          # 显示帮助
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --quick)
      MODE="quick"
      shift
      ;;
    --all)
      MODE="all"
      shift
      ;;
    --suite)
      if [[ $# -lt 2 ]]; then
        echo "错误: --suite 需要传入测试类名（例如 PlaybackCDNRoutingAndThroughputTests）" >&2
        exit 2
      fi
      MODE="custom"
      CUSTOM_SUITES+=("$2")
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

mkdir -p "$ROOT/build/logs"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
LOG_PATH="$ROOT/build/logs/unit-tests-${MODE}-${TIMESTAMP}.log"

XCODE_TEST_ARGS=(
  -project "$ROOT/bili.xcodeproj"
  -scheme bili
  -configuration Debug
  -destination "platform=iOS Simulator,id=$SIMULATOR_ID"
  -parallel-testing-enabled NO
  -collect-test-diagnostics never
  -skipPackagePluginValidation
  CODE_SIGNING_ALLOWED=NO
  CODE_SIGNING_REQUIRED=NO
)

if [[ "$MODE" == "all" ]]; then
  XCODE_TEST_ARGS+=(-only-testing:biliTests)
elif [[ "$MODE" == "custom" ]]; then
  for suite in "${CUSTOM_SUITES[@]}"; do
    if [[ "$suite" == biliTests/* ]]; then
      XCODE_TEST_ARGS+=(-only-testing:"$suite")
    else
      XCODE_TEST_ARGS+=(-only-testing:"biliTests/$suite")
    fi
  done
else
  for suite in "${QUICK_SUITES[@]}"; do
    XCODE_TEST_ARGS+=(-only-testing:"biliTests/$suite")
  done
fi

echo "==> cilicili 一键单元测试 [$MODE]"
echo "    模拟器: iPhone 18 Pro Max ($SIMULATOR_ID)"
echo "    缓存路径: $(python3 "$ROOT/Scripts/build-cache.py" path)"
echo "    完整日志: $LOG_PATH"

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git diff --check
fi

# Prevent a backgrounded simulator host app from blocking foreground playback assertions.
xcrun simctl terminate "$SIMULATOR_ID" cc.bili >/dev/null 2>&1 || true

START_EPOCH="$(date +%s)"
set +e
python3 "$ROOT/Scripts/build-cache.py" run -- xcodebuild test "${XCODE_TEST_ARGS[@]}" > "$LOG_PATH" 2>&1
XCODE_STATUS=$?
set -e
END_EPOCH="$(date +%s)"
ELAPSED=$((END_EPOCH - START_EPOCH))

python3 - "$LOG_PATH" "$ROOT" "$XCODE_STATUS" "$ELAPSED" <<'PY'
import collections
import re
import subprocess
import sys
from pathlib import Path

log_path = Path(sys.argv[1])
root = Path(sys.argv[2])
xcode_status = int(sys.argv[3])
elapsed = int(sys.argv[4])

text = log_path.read_text(errors='replace')
passed = collections.Counter()
failed_cases = []
skipped = 0

for line in text.splitlines():
    # Serial format:   Test Case '-[biliTests.Suite method]' passed (0.001 seconds).
    # Parallel format: Test case 'Suite.method()' passed on 'Clone 1 ...' (0.001 seconds)
    m = re.search(r"Test Case '-\[[^.]+\.([^ ]+) ([^\]]+)\]' (passed|failed|skipped)", line)
    if not m:
        m = re.search(r"Test case '([^.]+)\.([^']+)' (passed|failed|skipped)", line)
    if m:
        suite, case, status = m.group(1), m.group(2), m.group(3)
        if status == 'passed':
            passed[suite] += 1
        elif status == 'failed':
            failed_cases.append(f"{suite}.{case}")
        elif status == 'skipped':
            skipped += 1

compile_errors = [
    line for line in text.splitlines()
    if ': error:' in line and str(root) in line and ': error: -[' not in line
]

changed_files = set()
try:
    out = subprocess.check_output(
        ['git', 'status', '--porcelain'],
        cwd=str(root),
        text=True,
        stderr=subprocess.DEVNULL,
    )
    for row in out.splitlines():
        if len(row) >= 4:
            rel = row[3:].strip().split(' -> ')[-1]
            if rel.endswith('.swift'):
                changed_files.add(rel)
except Exception:
    pass

touched_warnings = []
if changed_files:
    seen = set()
    for line in text.splitlines():
        if ': warning:' not in line:
            continue
        for rel in changed_files:
            full = str(root / rel)
            if full in line and line not in seen:
                seen.add(line)
                touched_warnings.append(line.replace(str(root) + '/', ''))

print("\n================ 测试汇总 ================")
for suite in sorted(passed):
    print(f"  [PASS] {suite}: {passed[suite]}")
total_passed = sum(passed.values())
print(f"------------------------------------------")
print(f"  通过: {total_passed} | 失败: {len(failed_cases)} | 跳过: {skipped} | 耗时: {elapsed}s")

if changed_files:
    print(f"  当前改动 Swift 文件告警: {len(touched_warnings)}")
    for w in touched_warnings[:10]:
        print(f"    ! {w}")

if compile_errors:
    print("\n编译错误:")
    for err in compile_errors[:15]:
        print(f"  ✗ {err.replace(str(root) + '/', '')}")

if failed_cases:
    print("\n失败用例:")
    for item in failed_cases:
        print(f"  ✗ {item}")

if xcode_status == 0 and not failed_cases:
    print("\n结论: ✅ TEST SUCCEEDED")
else:
    print(f"\n结论: ❌ TEST FAILED (exit={xcode_status})，详见 {log_path}")
PY

exit "$XCODE_STATUS"
