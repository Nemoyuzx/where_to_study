#!/usr/bin/env bash
# Where To Study 鸿蒙 UI 冒烟测试（hdc + uitest）。
# 对应 iOS 端 native/apple/UITests/PrimaryNavigationSmokeTests 的关键断言：
# 1) 一级页面可导航；2) review-demo 示例模式展示本地数据；
# 3) 设置页账号/密码触摸聚焦与输入；4) 教学日历日/周/月/年四视图切换；
# 5) 宽屏（折叠屏展开/2in1/PC）侧栏导航与 macOS 时间线几何一致性。
# 用法：./scripts/native-harmony-ui-smoke.sh [deviceSerial] [wide|phone]
#   - 不传布局参数时按设备实际布局自动选择手机段/宽屏段（BUG-034 修复）；
#   - 显式传 "wide" 强制宽屏段、"phone" 强制手机段。
#   - 手机设备需先完成系统软键盘的首次启动引导（包括键盘布局选择）。
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK_DIR="${DEVECO_SDK_HOME:-/Applications/DevEco-Studio.app/Contents/sdk}"
HDC="${SDK_DIR}/default/openharmony/toolchains/hdc"
TARGET="${1:-}"
if [[ -z "${TARGET}" ]]; then
  TARGET="$("${HDC}" list targets | head -1)"
fi
if [[ -z "${TARGET}" ]]; then
  echo "未发现已连接的设备/模拟器。请先在 DevEco Device Manager 中启动模拟器。" >&2
  exit 1
fi
BUNDLE="com.nemoyu.wheretostudy"
# Release 构建明确忽略测试同意参数；冒烟套件必须运行在测试用 Debug HAP 上。
if ! "${HDC}" -t "${TARGET}" shell bm dump -n "${BUNDLE}" | grep -Eq '"debug"[[:space:]]*:[[:space:]]*true'; then
  echo "UI 冒烟需要先安装 Debug HAP；Release 不允许通过测试参数绕过隐私同意。" >&2
  exit 1
fi
HELPER="${ROOT_DIR}/scripts/harmony-ui-helper.py"
LAYOUT_DEV="/data/local/tmp/wts_smoke_layout.json"
LAYOUT_HOST="/tmp/wts_smoke_layout.json"

PASS=0
FAIL=0

display_metrics() {
  "${HDC}" -t "${TARGET}" shell hidumper -s DisplayManagerService -a -a 2>/dev/null |
    awk -F ':' '
      $1 ~ /^[[:space:]]*Width$/ { gsub(/[[:space:]]/, "", $2); width=$2 }
      $1 ~ /^[[:space:]]*Height$/ { gsub(/[[:space:]]/, "", $2); height=$2 }
      $1 ~ /^[[:space:]]*DensityInCurResolution$/ { gsub(/[[:space:]]/, "", $2); density=$2 }
      END { if (width != "" && height != "" && density != "") print width, height, density }
    '
}

dump_layout() {
  # BUG-035 修复：dump/recv 失败时显式报错并返回非零，避免基于过期布局断言。
  "${HDC}" -t "${TARGET}" shell rm -f "${LAYOUT_DEV}" >/dev/null 2>&1 || true
  rm -f "${LAYOUT_HOST}"
  local out
  out="$("${HDC}" -t "${TARGET}" shell uitest dumpLayout -p "${LAYOUT_DEV}" 2>&1)" || true
  sleep 1
  "${HDC}" -t "${TARGET}" file recv "${LAYOUT_DEV}" "${LAYOUT_HOST}" >/dev/null 2>&1 || true
  if [[ ! -s "${LAYOUT_HOST}" ]]; then
    echo "  ⚠ dumpLayout 失败：${out}" >&2
    return 1
  fi
}

find_text() {
  # find_text <text> [ymin] [ymax] -> "x1 y1 x2 y2"
  python3 "${HELPER}" "${LAYOUT_HOST}" find "$1" "${2:--1}" "${3:-1000000000}" 2>/dev/null || true
}

find_id() {
  # find_id <id> -> "x1 y1 x2 y2"
  python3 "${HELPER}" "${LAYOUT_HOST}" find-id "$1" 2>/dev/null || true
}

attr_by_id() {
  # attr_by_id <id> <attribute>
  python3 "${HELPER}" "${LAYOUT_HOST}" attr-id "$1" "$2" 2>/dev/null || true
}

assert_text() {
  # assert_text <描述> <text> [ymin] [ymax]
  local bounds
  bounds=""
  for _ in 1 2 3 4; do
    bounds="$(find_text "$2" "${3:--1}" "${4:-1000000000}")"
    if [[ -n "$bounds" ]]; then
      break
    fi
    sleep 1.5
    dump_layout || true
  done
  if [[ -n "$bounds" ]]; then
    PASS=$((PASS + 1))
    echo "  ✓ $1"
  else
    FAIL=$((FAIL + 1))
    echo "  ✗ $1（未找到文本：$2）" >&2
  fi
}

swipe_up() {
  # swipe_up：向上滑动一屏（用于查看折叠区域下方的内容）
  local width height density x start_y end_y
  read -r width height density <<<"$(display_metrics)"
  x=$(( width / 2 ))
  start_y=$(( height * 78 / 100 ))
  end_y=$(( height * 35 / 100 ))
  "${HDC}" -t "${TARGET}" shell uitest uiInput swipe "$x" "$start_y" "$x" "$end_y" 1500 \
    >/dev/null 2>&1
  sleep 1
}

tap_text() {
  # tap_text <text> [ymin] [ymax]
  local bounds x y x1 y1 x2 y2
  bounds="$(find_text "$1" "${2:--1}" "${3:-1000000000}")"
  if [[ -z "$bounds" ]]; then
    echo "  ✗ 点击失败：未找到文本 $1" >&2
    FAIL=$((FAIL + 1))
    return
  fi
  read -r x1 y1 x2 y2 <<<"$bounds"
  x=$(( (x1 + x2) / 2 ))
  y=$(( (y1 + y2) / 2 ))
  "${HDC}" -t "${TARGET}" shell uitest uiInput click "$x" "$y" >/dev/null 2>&1
  sleep 1
}

tap_id() {
  # tap_id <id>
  local bounds x y x1 y1 x2 y2
  bounds="$(find_id "$1")"
  if [[ -z "$bounds" ]]; then
    echo "  ✗ 点击失败：未找到 ID $1" >&2
    FAIL=$((FAIL + 1))
    return
  fi
  read -r x1 y1 x2 y2 <<<"$bounds"
  x=$(( (x1 + x2) / 2 ))
  y=$(( (y1 + y2) / 2 ))
  "${HDC}" -t "${TARGET}" shell uitest uiInput click "$x" "$y" >/dev/null 2>&1
  sleep 1
}

assert_id_attr() {
  # assert_id_attr <描述> <id> <attribute> <expected>
  local actual
  dump_layout || true
  actual="$(attr_by_id "$2" "$3")"
  if [[ "$actual" == "$4" ]]; then
    PASS=$((PASS + 1))
    echo "  ✓ $1"
  else
    FAIL=$((FAIL + 1))
    echo "  ✗ $1（$2.$3：期望 $4，实际 ${actual:-<空>}）" >&2
  fi
}

assert_id_exists() {
  # assert_id_exists <描述> <id>
  local bounds
  dump_layout || true
  bounds="$(find_id "$2")"
  if [[ -n "$bounds" ]]; then
    PASS=$((PASS + 1))
    echo "  ✓ $1"
  else
    FAIL=$((FAIL + 1))
    echo "  ✗ $1（未找到 ID：$2）" >&2
  fi
}

assert_phone_navigation_bottom_clearance() {
  local width height density id bounds x1 y1 x2 y2 clearance failed
  read -r width height density <<<"$(display_metrics)"
  if [[ -z "${height:-}" || -z "${density:-}" ]]; then
    FAIL=$((FAIL + 1))
    echo "  ✗ 无法读取屏幕高度或像素密度" >&2
    return
  fi
  failed=0
  for id in navigation.planner navigation.calendar navigation.courses navigation.query navigation.settings; do
    bounds="$(find_id "$id")"
    if [[ -z "$bounds" ]]; then
      failed=1
      continue
    fi
    read -r x1 y1 x2 y2 <<<"$bounds"
    clearance="$(awk -v screen="$height" -v bottom="$y2" -v scale="$density" \
      'BEGIN { printf "%.2f", (screen - bottom) / scale }')"
    if ! awk -v value="$clearance" 'BEGIN { exit !(value >= 28) }'; then
      echo "  ✗ $id 底部净空仅 ${clearance}vp（要求 >= 28vp）" >&2
      failed=1
    fi
  done
  if [[ "$failed" -eq 0 ]]; then
    PASS=$((PASS + 1))
    echo "  ✓ 五个手机导航控件底部净空均不小于 28vp"
  else
    FAIL=$((FAIL + 1))
  fi
}

assert_wide_calendar_week_geometry() {
  local wts_metrics_width wts_metrics_height wts_metrics_density
  local wts_root_bounds wts_scroll_bounds wts_all_day_axis_bounds wts_timeline_axis_bounds
  local wts_timeline_body_bounds
  local wts_first_all_day_bounds wts_last_all_day_bounds wts_first_header_bounds wts_last_header_bounds
  read -r wts_metrics_width wts_metrics_height wts_metrics_density <<<"$(display_metrics)"
  wts_root_bounds="$(find_id 'calendar.expanded.root')"
  wts_scroll_bounds="$(find_id 'calendar.expanded.timeline-scroll')"
  wts_all_day_axis_bounds="$(find_id 'calendar.expanded.all-day-axis')"
  wts_timeline_axis_bounds="$(find_id 'calendar.expanded.timeline-axis-header')"
  wts_timeline_body_bounds="$(find_id 'calendar.expanded.timeline-body')"
  wts_first_all_day_bounds="$(find_id 'calendar.expanded.all-day.0')"
  wts_last_all_day_bounds="$(find_id 'calendar.expanded.all-day.6')"
  wts_first_header_bounds="$(find_id 'calendar.expanded.day-header.0')"
  wts_last_header_bounds="$(find_id 'calendar.expanded.day-header.6')"

  if [[ -z "${wts_metrics_density:-}" || -z "$wts_root_bounds" || -z "$wts_scroll_bounds" ||
    -z "$wts_all_day_axis_bounds" || -z "$wts_timeline_axis_bounds" ||
    -z "$wts_timeline_body_bounds" ||
    -z "$wts_first_all_day_bounds" || -z "$wts_last_all_day_bounds" ||
    -z "$wts_first_header_bounds" || -z "$wts_last_header_bounds" ]]; then
    FAIL=$((FAIL + 1))
    echo "  ✗ 宽屏周视图几何节点不完整" >&2
    return
  fi

  local wts_root_x1 wts_root_y1 wts_root_x2 wts_root_y2
  local wts_scroll_x1 wts_scroll_y1 wts_scroll_x2 wts_scroll_y2
  local wts_all_day_axis_x1 wts_all_day_axis_y1 wts_all_day_axis_x2 wts_all_day_axis_y2
  local wts_timeline_axis_x1 wts_timeline_axis_y1 wts_timeline_axis_x2 wts_timeline_axis_y2
  local wts_timeline_body_x1 wts_timeline_body_y1 wts_timeline_body_x2 wts_timeline_body_y2
  local wts_first_all_day_x1 wts_first_all_day_y1 wts_first_all_day_x2 wts_first_all_day_y2
  local wts_last_all_day_x1 wts_last_all_day_y1 wts_last_all_day_x2 wts_last_all_day_y2
  local wts_first_header_x1 wts_first_header_y1 wts_first_header_x2 wts_first_header_y2
  local wts_last_header_x1 wts_last_header_y1 wts_last_header_x2 wts_last_header_y2
  read -r wts_root_x1 wts_root_y1 wts_root_x2 wts_root_y2 <<<"$wts_root_bounds"
  read -r wts_scroll_x1 wts_scroll_y1 wts_scroll_x2 wts_scroll_y2 <<<"$wts_scroll_bounds"
  read -r wts_all_day_axis_x1 wts_all_day_axis_y1 wts_all_day_axis_x2 wts_all_day_axis_y2 \
    <<<"$wts_all_day_axis_bounds"
  read -r wts_timeline_axis_x1 wts_timeline_axis_y1 wts_timeline_axis_x2 wts_timeline_axis_y2 \
    <<<"$wts_timeline_axis_bounds"
  read -r wts_timeline_body_x1 wts_timeline_body_y1 wts_timeline_body_x2 wts_timeline_body_y2 \
    <<<"$wts_timeline_body_bounds"
  read -r wts_first_all_day_x1 wts_first_all_day_y1 wts_first_all_day_x2 wts_first_all_day_y2 \
    <<<"$wts_first_all_day_bounds"
  read -r wts_last_all_day_x1 wts_last_all_day_y1 wts_last_all_day_x2 wts_last_all_day_y2 \
    <<<"$wts_last_all_day_bounds"
  read -r wts_first_header_x1 wts_first_header_y1 wts_first_header_x2 wts_first_header_y2 \
    <<<"$wts_first_header_bounds"
  read -r wts_last_header_x1 wts_last_header_y1 wts_last_header_x2 wts_last_header_y2 \
    <<<"$wts_last_header_bounds"

  local wts_scroll_height_vp wts_bottom_gap_vp wts_axis_delta wts_first_delta wts_last_delta
  local wts_header_to_all_day_delta wts_all_day_to_body_delta
  wts_scroll_height_vp="$(awk -v top="$wts_scroll_y1" -v bottom="$wts_scroll_y2" \
    -v scale="$wts_metrics_density" 'BEGIN { printf "%.2f", (bottom - top) / scale }')"
  wts_bottom_gap_vp="$(awk -v root="$wts_root_y2" -v bottom="$wts_scroll_y2" \
    -v scale="$wts_metrics_density" 'BEGIN { printf "%.2f", (root - bottom) / scale }')"
  wts_axis_delta=$((wts_all_day_axis_x2 - wts_timeline_axis_x2))
  wts_first_delta=$((wts_first_all_day_x1 - wts_first_header_x1))
  wts_last_delta=$((wts_last_all_day_x2 - wts_last_header_x2))
  wts_header_to_all_day_delta=$((wts_all_day_axis_y1 - wts_timeline_axis_y2))
  wts_all_day_to_body_delta=$((wts_timeline_body_y1 - wts_all_day_axis_y2))
  ((wts_axis_delta < 0)) && wts_axis_delta=$((-wts_axis_delta))
  ((wts_first_delta < 0)) && wts_first_delta=$((-wts_first_delta))
  ((wts_last_delta < 0)) && wts_last_delta=$((-wts_last_delta))
  ((wts_header_to_all_day_delta < 0)) &&
    wts_header_to_all_day_delta=$((-wts_header_to_all_day_delta))
  ((wts_all_day_to_body_delta < 0)) &&
    wts_all_day_to_body_delta=$((-wts_all_day_to_body_delta))

  if awk -v value="$wts_scroll_height_vp" 'BEGIN { exit !(value >= 480) }'; then
    PASS=$((PASS + 1))
    echo "  ✓ 宽屏时间线视口高度 ${wts_scroll_height_vp}vp"
  else
    FAIL=$((FAIL + 1))
    echo "  ✗ 宽屏时间线视口仅 ${wts_scroll_height_vp}vp（要求 >= 480vp）" >&2
  fi
  if awk -v value="$wts_bottom_gap_vp" 'BEGIN { exit !(value >= -1 && value <= 96) }'; then
    PASS=$((PASS + 1))
    echo "  ✓ 宽屏时间线填满根视口（底部余量 ${wts_bottom_gap_vp}vp）"
  else
    FAIL=$((FAIL + 1))
    echo "  ✗ 宽屏时间线底部余量 ${wts_bottom_gap_vp}vp（要求 <= 96vp）" >&2
  fi
  if ((wts_axis_delta <= 1 && wts_first_delta <= 1 && wts_last_delta <= 1)); then
    PASS=$((PASS + 1))
    echo "  ✓ 全天行与时间线七个日期列水平对齐"
  else
    FAIL=$((FAIL + 1))
    echo "  ✗ 全天行与时间线错位（轴/首列/末列=${wts_axis_delta}/${wts_first_delta}/${wts_last_delta}px）" >&2
  fi
  if ((wts_header_to_all_day_delta <= 2 && wts_all_day_to_body_delta <= 2)); then
    PASS=$((PASS + 1))
    echo "  ✓ 日期头、全天行与时间轴按 macOS 顺序无缝衔接"
  else
    FAIL=$((FAIL + 1))
    echo "  ✗ 日期头/全天行/时间轴垂直错位（${wts_header_to_all_day_delta}/${wts_all_day_to_body_delta}px）" >&2
  fi
  if ((wts_first_header_x1 >= wts_scroll_x1 && wts_last_header_x2 <= wts_scroll_x2 + 1)); then
    PASS=$((PASS + 1))
    echo "  ✓ 周一至周日完整位于时间线视口内"
  else
    FAIL=$((FAIL + 1))
    echo "  ✗ 周日期列超出时间线视口" >&2
  fi
}

assert_wide_calendar_scrolls_to_end() {
  local width height density x start_y end_y bounds x1 y1 x2 y2
  read -r width height density <<<"$(display_metrics)"
  x=$(( width * 3 / 4 ))
  start_y=$(( height * 82 / 100 ))
  end_y=$(( height * 34 / 100 ))
  for _ in 1 2 3; do
    "${HDC}" -t "${TARGET}" shell uitest uiInput swipe "$x" "$start_y" "$x" "$end_y" 500 \
      >/dev/null 2>&1
    sleep 0.5
  done
  dump_layout || true
  bounds="$(find_text '22:00')"
  if [[ -n "$bounds" ]]; then
    read -r x1 y1 x2 y2 <<<"$bounds"
  fi
  if [[ -n "$bounds" && "$y1" -ge 0 && "$y2" -le "$height" ]]; then
    PASS=$((PASS + 1))
    echo "  ✓ 宽屏时间线可滚动至 22:00"
  else
    FAIL=$((FAIL + 1))
    echo "  ✗ 宽屏时间线未能滚动至可见的 22:00" >&2
  fi
}

launch_app() {
  # launch_app <flag>  flag: uiTesting | reviewDemo
  "${HDC}" -t "${TARGET}" shell aa force-stop "${BUNDLE}" >/dev/null 2>&1 || true
  sleep 1
  # 只在 DEBUG 构建且显式 UI 测试模式中生效，不修改真实同意记录。
  "${HDC}" -t "${TARGET}" shell aa start -b "${BUNDLE}" -a EntryAbility \
    "--pb" "$1" true --pb privacyConsentAcceptedForTesting true >/dev/null 2>&1
  sleep 4
}

detect_layout_mode() {
  # 依据首屏是否出现侧栏（BUPT 标题）判定宽屏/手机布局（BUG-034 修复）。
  launch_app reviewDemo
  dump_layout || true
  if [[ -n "$(find_text "BUPT")" ]]; then
    echo "wide"
  else
    echo "phone"
  fi
}

echo "== 鸿蒙 UI 冒烟测试（target: ${TARGET}）=="
MODE="${2:-auto}"
if [[ "${MODE}" == "auto" ]]; then
  MODE="$(detect_layout_mode)"
  echo "== 检测到布局模式：${MODE} =="
fi

if [[ "${MODE}" == "phone" ]]; then
echo "[1] 三个一级页面可导航（uiTesting 模式）"
launch_app uiTesting
dump_layout || true
assert_text "空教室页标题" "联动查询"
assert_phone_navigation_bottom_clearance
tap_id "navigation.calendar"
dump_layout || true
assert_text "教学日历页" "今天"
tap_id "navigation.settings"
dump_layout || true
assert_text "设置页" "个人账户"
tap_id "navigation.planner"
dump_layout || true
assert_text "返回空教室页" "联动查询"

echo "[2] review-demo 示例模式展示本地数据"
launch_app reviewDemo
dump_layout || true
assert_id_exists "示例模式图标" "sample_mode_indicator"
swipe_up
dump_layout || true
assert_text "示例课表课程" "数据挖掘"
tap_id "navigation.settings"
swipe_up
dump_layout || true
assert_text "本地安全存储说明" "账号和密码仅保存于本机，并由 HarmonyOS ASSET 安全存储保护。"

echo "[3] 设置页账号与密码可触摸聚焦并输入"
launch_app uiTestingLive
dump_layout || true
tap_id "navigation.settings"
dump_layout || true
tap_id "settings_account_input"
assert_id_attr "学号输入框获得焦点" "settings_account_input" "focused" "true"
"${HDC}" -t "${TARGET}" shell uitest uiInput text 2026000000 >/dev/null 2>&1
assert_id_attr "学号输入框可输入" "settings_account_input" "text" "2026000000"
tap_id "settings_password_input"
assert_id_attr "密码输入框获得焦点" "settings_password_input" "focused" "true"

echo "[4] 教学日历日/周/月/年四视图切换"
launch_app reviewDemo
dump_layout || true
tap_id "navigation.calendar"
dump_layout || true
assert_text "周视图标题" "周"
tap_text "日"
dump_layout || true
assert_text "日视图模式按钮" "日"
tap_text "月"
dump_layout || true
assert_text "月视图模式按钮" "月"
assert_text "月视图星期表头" "一"
read -r current_month_id next_month_id next_month_summary_id next_month_title <<<"$(python3 - <<'PY'
import calendar
from datetime import datetime
from zoneinfo import ZoneInfo
today = datetime.now(ZoneInfo('Asia/Shanghai'))
year, month = today.year, today.month
next_year = year + (1 if month == 12 else 0)
next_month = 1 if month == 12 else month + 1
next_day = min(today.day, calendar.monthrange(next_year, next_month)[1])
print(f'calendar.mobile.month-page.{year:04d}-{month:02d}',
      f'calendar.mobile.month-page.{next_year:04d}-{next_month:02d}',
      f'calendar.mobile.month-summary.{next_year:04d}-{next_month:02d}-{next_day:02d}',
      f'{next_year}年{next_month}月')
PY
)"
tap_text "›" 0 800
dump_layout || true
assert_text "月视图翻页后标题更新" "$next_month_title"
assert_id_exists "动画结束后保留目标月份网格" "$next_month_id"
# 默认展示完整月网格时，详情 List 为隐藏状态。展开详情再验证选中日期。
if [[ -n "$(find_id 'calendar.mobile.month-handle.0')" ]]; then
  tap_id 'calendar.mobile.month-handle.0'
  dump_layout || true
fi
assert_id_exists "动画结束后日期详情同步到目标月份" "$next_month_summary_id"
tap_text "‹" 0 800
dump_layout || true
assert_id_exists "反向翻页后恢复原月份网格" "$current_month_id"
tap_text "年"
dump_layout || true
assert_text "年视图说明" "颜色越深表示当天日程越多"
assert_text "年视图一月" "1月"
fi

if [[ "${MODE}" == "wide" ]]; then
echo "[5] 宽屏（折叠屏展开/2in1/PC）侧栏导航"
launch_app reviewDemo
dump_layout || true
assert_text "侧栏标题 BUPT" "BUPT"
assert_text "侧栏应用名" "Where To Study"
tap_text "教学日历" 100 1000
dump_layout || true
assert_text "日历页（宽屏详情区）" "今天"
assert_wide_calendar_week_geometry
assert_wide_calendar_scrolls_to_end
tap_text "设置" 100 1000
dump_layout || true
assert_text "设置页" "个人账户"
tap_text "空教室" 100 1000
dump_layout || true
assert_text "返回空教室页" "联动查询"
fi

echo
echo "== 结果：通过 ${PASS}，失败 ${FAIL} =="
if [[ "${FAIL}" -gt 0 ]]; then
  exit 1
fi
