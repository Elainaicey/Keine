#!/usr/bin/env bash
# Journal 查询通过运行时调用这些测试替身。
# shellcheck disable=SC2317,SC2329
set -Eeuo pipefail
IFS=$'\n\t'

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1 && pwd)"
. "$ROOT_DIR/src/core/runtime.sh"
. "$ROOT_DIR/src/core/ui.sh"
. "$ROOT_DIR/src/core/validation.sh"
. "$ROOT_DIR/src/features/services/journal.sh"

ui_page() { :; }
ui_section() { :; }
ui_action() { :; }
ui_menu_footer() { :; }
ui_hint() { :; }
ui_empty() { :; }
ui_note() { :; }
unit_exists() { [[ "$1" == "nginx.service" ]]; }
read_input() {
  case "$1" in
    "时间范围") printf '3' ;;
    "优先级") printf '2' ;;
    "systemd 单元") printf 'nginx.service' ;;
    "关键词") printf 'failure' ;;
    *) printf '%s' "${2:-}" ;;
  esac
}
journalctl() {
  printf 'failure'
  printf ' <%s>' "$@"
  printf '\nordinary message\n'
}

output="$(services_journal_query)"
grep -q 'failure.*<--since>.*<-24 hours>.*<-p>.*<warning>.*<-u>.*<nginx.service>' <<<"$output" || {
  printf 'FAIL: Journal 条件没有安全分发为独立参数\n' >&2
  exit 1
}
if grep -q 'ordinary message' <<<"$output"; then
  printf 'FAIL: Journal 关键词筛选没有排除不匹配日志\n' >&2
  exit 1
fi

journalctl() { printf 'access denied\n' >&2; return 1; }
if output="$(services_journal_query 2>&1)"; then die 'Journal 查询失败却返回了空结果'; fi
[[ "$output" == *access\ denied* && "$output" == *查询失败* ]] || die 'Journal 没有保留查询失败原因'

read_input() { printf 08; }
confirm() { :; }
require_root() { :; }
audit() { :; }
run() { printf '%s\n' "$*"; }
output="$(services_journal_vacuum time 2>&1)"
[[ "$output" == *--vacuum-time=8d* ]] || die 'Journal 清理天数未按十进制解析'

printf 'PASS: journal\n'
