#!/usr/bin/env bash

UI_WIDTH=80
UI_LABEL_WIDTH=18
UI_TEXT_WIDTH=0
declare -A UI_WIDTH_CACHE=()

ui_detect_width() {
  local columns="${COLUMNS:-}"
  if [[ ! "$columns" =~ ^[1-9][0-9]{0,4}$ && -t 1 && "${TERM:-dumb}" != dumb ]] && command_exists tput; then
    columns="$(tput cols 2>/dev/null)" || columns=""
  fi
  [[ "$columns" =~ ^[1-9][0-9]{0,4}$ ]] || columns=80
  (( columns < 32 )) && columns=32
  (( columns > 100 )) && columns=100
  UI_WIDTH="$columns"
}

ui_clear() {
  if [[ -t 1 && "${TERM:-dumb}" != dumb ]] && command_exists clear; then clear 2>/dev/null || true; fi
}

ui_repeat() {
  local character="$1" count="$2" line
  (( count > 0 )) || return 0
  printf -v line '%*s' "$count" ''
  printf '%s' "${line// /$character}"
}

ui_measure_width() {
  local value="$1" width measured ansi_pattern=$'\033''\[[0-9;]*m'
  if [[ -z "$value" ]]; then UI_TEXT_WIDTH=0; return 0; fi
  if [[ -n "${UI_WIDTH_CACHE[$value]:-}" ]]; then UI_TEXT_WIDTH="${UI_WIDTH_CACHE[$value]}"; return 0; fi
  measured="$value"
  while [[ "$measured" =~ $ansi_pattern ]]; do
    measured="${measured//"${BASH_REMATCH[0]}"/}"
  done
  width="$(printf '%s' "$measured" | wc -L 2>/dev/null)"
  width="${width//[[:space:]]/}"
  [[ "$width" =~ ^[0-9]+$ ]] || width="${#measured}"
  # 缓存仅存在于当前进程；限制动态内容的数量，不在磁盘上留下 UI 状态。
  ((${#UI_WIDTH_CACHE[@]} < 1024)) || UI_WIDTH_CACHE=()
  UI_WIDTH_CACHE["$value"]="$width"
  UI_TEXT_WIDTH="$width"
}

ui_display_width() {
  ui_measure_width "$1"
  printf '%s' "$UI_TEXT_WIDTH"
}

ui_pad() {
  local value="$1" target="$2" width padding
  ui_measure_width "$value"; width="$UI_TEXT_WIDTH"
  padding=$((target - width))
  printf '%s' "$value"
  if (( padding > 0 )); then ui_repeat ' ' "$padding"; else printf ' '; fi
}

ui_color_for_state() {
  local ui_palette_color
  case "${1:-neutral}" in
    good|success) ui_palette_color="$GREEN" ;;
    warn|warning) ui_palette_color="$YELLOW" ;;
    bad|danger) ui_palette_color="$RED" ;;
    primary) ui_palette_color="$CYAN" ;;
    accent) ui_palette_color="$MAGENTA" ;;
    action) ui_palette_color="$BLUE" ;;
    muted|disabled) ui_palette_color="$MUTED" ;;
    *) ui_palette_color="$WHITE" ;;
  esac
  if [[ $# -gt 1 ]]; then printf -v "$2" '%s' "$ui_palette_color"
  else printf '%s' "$ui_palette_color"; fi
}

ui_rule() {
  printf '%b' "$MUTED"
  ui_repeat '─' "$UI_WIDTH"
  printf '%b\n' "$NC"
}

ui_page() {
  local title="$1" subtitle="${2:-}"
  ui_clear
  ui_detect_width
  printf '\n%bKEINE%b %b›%b %b%s%b' \
    "$CYAN$BOLD" "$NC" "$MUTED" "$NC" "$WHITE$BOLD" "$title" "$NC"
  ui_preview_label
  printf '\n'
  if [[ -n "$subtitle" ]]; then
    printf '  %b%s%b\n' "$MUTED" "$subtitle" "$NC"
  fi
  ui_rule
}

ui_badge() {
  local label="$1" color="${2:-$GREEN}"
  printf '%b●%b %b%s%b' "$color" "$NC" "$color$BOLD" "$label" "$NC"
}

ui_banner() {
  ui_clear
  ui_detect_width
  printf '\n%bKEINE%b  %bv%s%b' "$CYAN$BOLD" "$NC" "$MUTED" "$KEINE_VERSION" "$NC"
  ui_preview_label
  printf '\n'
  ui_rule
}

ui_preview_label() {
  if (( DRY_RUN == 1 )); then printf '  %b· 预览%b' "$YELLOW" "$NC"; fi
}

ui_context() { printf '  %b›%b %b%s%b\n' "$MAGENTA" "$NC" "$MUTED" "$1" "$NC"; }

ui_menu_key() {
  local key="$1" color="${2:-$CYAN}"
  # Menu shortcuts are ASCII letters or digits.
  printf '%b[%s]%b' "$color$BOLD" "$key" "$NC"
  ui_repeat ' ' "$((2 - ${#key}))"
}

ui_item() {
  local style=action
  [[ "$1" != 0 ]] || style=muted
  ui_action "$1" "$2" "$style" "${3:-}"
}

ui_action() {
  local number="$1" title="$2" style="${3:-action}" hint="${4:-}" color number_color hint_width=0 title_width
  ui_color_for_state "$style" color
  number_color="$color"
  [[ "$style" != action ]] || number_color="$CYAN"
  printf '  '
  ui_menu_key "$number" "$number_color"
  printf ' %b%s%b' "$color$BOLD" "$title" "$NC"
  if [[ -n "$hint" ]]; then
    ui_measure_width "$title"; title_width="$UI_TEXT_WIDTH"
    ui_measure_width "$hint"; hint_width="$UI_TEXT_WIDTH"
    if (( title_width > 22 || hint_width > UI_WIDTH - 30 )); then
      printf '\n       %b%s%b' "$MUTED" "$hint" "$NC"
    else
      ui_repeat ' ' "$((23 - title_width))"
      printf '%b%s%b' "$MUTED" "$hint" "$NC"
    fi
  fi
  printf '\n'
}

ui_menu_footer() {
  local label="${1:-返回}" footer_width
  printf '\n'
  if [[ "$label" == 退出 ]]; then
    ui_action 0 "退出" muted
    printf '\n'
    return 0
  fi
  ui_measure_width "  [0] $label   [H] 首页   [Q] 退出"
  footer_width="$UI_TEXT_WIDTH"
  if (( footer_width <= UI_WIDTH )); then
    printf '  %b[0] %s   [H] 首页   [Q] 退出%b\n' "$MUTED" "$label" "$NC"
  else
    ui_action 0 "$label" muted
    printf '  %b[H] 首页   [Q] 退出%b\n' "$MUTED" "$NC"
  fi
  printf '\n'
}

ui_read_choice() {
  local ui_choice_target="$1" ui_choice_answer
  [[ "$ui_choice_target" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]] || return 1
  ui_choice_answer="$(read_input "${2:-选择}" "${3:-0}" 0)"
  ui_choice_answer="${ui_choice_answer#"${ui_choice_answer%%[![:space:]]*}"}"
  ui_choice_answer="${ui_choice_answer%"${ui_choice_answer##*[![:space:]]}"}"
  ui_choice_answer="${ui_choice_answer:-${3:-0}}"
  case "$ui_choice_answer" in
    Q|q) exit 0 ;;
    H|h) navigation_home; return ;;
  esac
  printf -v "$ui_choice_target" '%s' "$ui_choice_answer"
}

ui_state_item() {
  local number="$1" title="$2" value="$3" state="${4:-neutral}" hint="${5:-}"
  local color number_color="$CYAN" title_color="$BLUE" detail_width=0 title_width value_width
  ui_color_for_state "$state" color
  if [[ "$number" == "0" ]]; then
    number_color="$MUTED"
    title_color="$MUTED"
  fi
  printf '  '
  ui_menu_key "$number" "$number_color"
  printf ' %b%s%b' "$title_color$BOLD" "$title" "$NC"
  ui_measure_width "$title"; title_width="$UI_TEXT_WIDTH"
  ui_measure_width "$value"; value_width="$UI_TEXT_WIDTH"
  if (( title_width > 22 || value_width > UI_WIDTH - 33 )); then
    printf '\n       '
  else
    ui_repeat ' ' "$((23 - title_width))"
  fi
  printf '%b● %s%b' "$color$BOLD" "$value" "$NC"
  if [[ -n "$hint" ]]; then
    ui_measure_width "● $value  $hint"; detail_width="$UI_TEXT_WIDTH"
    if (( detail_width > UI_WIDTH - 33 )); then
      printf '\n       %b%s%b' "$MUTED" "$hint" "$NC"
    else
      printf '  %b%s%b' "$MUTED" "$hint" "$NC"
    fi
  fi
  printf '\n'
}

ui_key_value() {
  local prefix="$1" prefix_width="$2" label="$3" value="$4" value_color="$5" value_width label_width
  ui_measure_width "$value"; value_width="$UI_TEXT_WIDTH"
  ui_measure_width "$label"; label_width="$UI_TEXT_WIDTH"
  if (( label_width >= UI_LABEL_WIDTH || prefix_width + UI_LABEL_WIDTH + value_width > UI_WIDTH )); then
    printf '%b%b%s%b\n%b  %b%s%b\n' "$prefix" "$MUTED" "$label" "$NC" "$prefix" "$value_color" "$value" "$NC"
    return 0
  fi
  printf '%b%b' "$prefix" "$MUTED"
  ui_pad "$label" "$UI_LABEL_WIDTH"
  printf '%b%b%s%b\n' "$NC" "$value_color" "$value" "$NC"
}

ui_kv() { ui_key_value '  ' 2 "$1" "$2" "${3:-$WHITE}"; }

ui_status() {
  local label="$1" value="$2" state="${3:-neutral}" color
  ui_color_for_state "$state" color
  ui_kv "$label" "● $value" "$color"
}

ui_check() {
  local state="$1" message="$2"
  case "$state" in
    pass) printf '  %b✓%b %s\n' "$GREEN" "$NC" "$message" ;;
    warn) printf '  %b!%b %s\n' "$YELLOW" "$NC" "$message" ;;
    fail) printf '  %b×%b %s\n' "$RED" "$NC" "$message" ;;
    *) die "未知检查状态：$state" ;;
  esac
}

ui_progress() {
  local label="$1" current="$2" total="$3" unit="${4:-}" percent=0 bar_width=16 filled empty color="$GREEN" bar value
  if [[ "$current" =~ ^[0-9]{1,16}$ && "$total" =~ ^[0-9]{1,16}$ ]] && (( 10#$total > 0 )); then
    percent=$((10#$current * 100 / 10#$total))
  fi
  (( percent > 100 )) && percent=100
  (( percent >= 70 )) && color="$YELLOW"
  (( percent >= 90 )) && color="$RED"
  (( UI_WIDTH >= 56 )) || bar_width=8
  filled=$((percent * bar_width / 100))
  empty=$((bar_width - filled))
  printf -v filled '%*s' "$filled" ''
  printf -v empty '%*s' "$empty" ''
  printf -v bar '%b%s%b%s%b' "$color" "${filled// /█}" "$MUTED" "${empty// /░}" "$NC"
  printf -v value '%s  %b%3s%%%b  %s/%s%s' "$bar" "$color" "$percent" "$NC" "$current" "$total" "${unit:+ $unit}"
  ui_kv "$label" "$value"
}

ui_section() {
  local title="$1" style="${2:-accent}" color
  ui_color_for_state "$style" color
  printf '\n  %b%s%b\n' "$color$BOLD" "$title" "$NC"
}

ui_panel_begin() {
  local title="$1" title_width fill
  ui_measure_width "$title"; title_width="$UI_TEXT_WIDTH"
  fill=$((UI_WIDTH - title_width - 4))
  (( fill < 1 )) && fill=1
  printf '\n%b╭─%b %b%s%b %b' "$MUTED" "$NC" "$WHITE$BOLD" "$title" "$NC" "$MUTED"
  ui_repeat '─' "$fill"
  printf '%b\n' "$NC"
}

ui_panel_kv() {
  ui_key_value "${MUTED}│${NC}  " 3 "$1" "$2" "${3:-$WHITE}"
}

ui_panel_end() {
  printf '%b╰' "$MUTED"
  ui_repeat '─' "$((UI_WIDTH - 1))"
  printf '%b\n' "$NC"
}

ui_stats() {
  local label1="$1" value1="$2" label2="$3" value2="$4" label3="$5" value3="$6"
  printf '\n'
  ui_metric_row "$label1" "$value1" primary "$label2" "$value2" primary "$label3" "$value3" primary
}

ui_health_summary() {
  local passed="$1" warnings="$2" failures="$3"
  printf '\n  %b通过%b %b%s%b   %b关注%b %b%s%b   %b异常%b %b%s%b\n' \
    "$MUTED" "$NC" "$GREEN$BOLD" "$passed" "$NC" \
    "$MUTED" "$NC" "$YELLOW$BOLD" "$warnings" "$NC" \
    "$MUTED" "$NC" "$RED$BOLD" "$failures" "$NC"
}

ui_metric_cell() {
  local label="$1" value="$2" state="$3" target="$4"
  local color width padding plain
  ui_color_for_state "$state" color
  plain="● $label  $value"
  ui_measure_width "$plain"; width="$UI_TEXT_WIDTH"
  padding=$((target - width))
  (( padding < 1 )) && padding=1
  printf '%b●%b %b%s%b  %b%s%b' \
    "$color" "$NC" "$MUTED" "$label" "$NC" "$color$BOLD" "$value" "$NC"
  ui_repeat ' ' "$padding"
}

ui_metric_row() {
  local label1="$1" value1="$2" state1="$3"
  local label2="$4" value2="$5" state2="$6"
  local label3="$7" value3="$8" state3="$9"
  local usable column1 column2 column3 width1 width2 width3
  usable=$((UI_WIDTH - 2))
  column1=$((usable / 3))
  column2="$column1"
  column3=$((usable - column1 - column2))
  ui_measure_width "● $label1  $value1"; width1="$UI_TEXT_WIDTH"
  ui_measure_width "● $label2  $value2"; width2="$UI_TEXT_WIDTH"
  ui_measure_width "● $label3  $value3"; width3="$UI_TEXT_WIDTH"
  if (( UI_WIDTH < 76 || width1 >= column1 || width2 >= column2 || width3 >= column3 )); then
    ui_status "$label1" "$value1" "$state1"
    ui_status "$label2" "$value2" "$state2"
    ui_status "$label3" "$value3" "$state3"
    return 0
  fi
  printf '  '
  ui_metric_cell "$label1" "$value1" "$state1" "$column1"
  ui_metric_cell "$label2" "$value2" "$state2" "$column2"
  ui_metric_cell "$label3" "$value3" "$state3" "$column3"
  printf '\n'
}

ui_callout() {
  local state="$1" title="$2" message="${3:-}" color
  ui_color_for_state "$state" color
  printf '  %b┃%b %b%s%b\n' "$color$BOLD" "$NC" "$color$BOLD" "$title" "$NC"
  if [[ -n "$message" ]]; then
    printf '  %b┃%b   %b%s%b\n' "$color" "$NC" "$MUTED" "$message" "$NC"
  fi
}

ui_empty() { printf '  %b◇%b %b%s%b\n' "$MUTED" "$NC" "$MUTED" "$1" "$NC"; }
ui_hint() { printf '  %b↳%b %b%s%b\n' "$MAGENTA" "$NC" "$MUTED" "$1" "$NC"; }
ui_note() { printf '\n  %bℹ%b  %b%s%b\n' "$BLUE$BOLD" "$NC" "$BLUE" "$1" "$NC"; }
ui_success() { printf '\n  %b✓%b  %b%s%b\n' "$GREEN$BOLD" "$NC" "$GREEN" "$1" "$NC"; }
ui_danger() { printf '\n  %b!%b  %b%s%b\n' "$RED$BOLD" "$NC" "$RED$BOLD" "$1" "$NC" >&2; }
