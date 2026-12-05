#!/usr/bin/env bash
# Menu handlers are replaced with local stubs. No system actions are run.
# shellcheck disable=SC2034,SC2317,SC2329
set -Eeuo pipefail
IFS=$'\n\t'

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT_DIR/bin/keine"

platform_detect() { OS_NAME=Debian; ARCH=amd64; MEMORY_MB=1024; }
pause() { :; }
ui_read_choice() {
  (( cursor < ${#inputs[@]} )) || die '菜单未返回到预期层级'
  printf -v "$1" '%s' "${inputs[cursor]}"
  cursor=$((cursor+1))
}

expect_route() {
  local menu="$1" expected="$2" cursor=0 visited=''
  shift 2
  local inputs=("$@")
  "$menu" >/dev/null
  [[ "$visited" == "$expected" && "$cursor" == "${#inputs[@]}" ]] || die "菜单路径错误：$menu → $visited"
}

require_root() { :; }
confirm() { :; }
service_exists() { return 1; }
run() { "$@"; }
audit() { visited+='verified'; }
timedatectl() {
  case "$1:${3:-}" in
    show:Timezone) printf 'UTC\n' ;;
    show:NTP)
      if [[ -n "$visited" ]]; then return 1; fi
      printf '%s\n' "$ntp_state" ;;
    show:NTPSynchronized) printf 'yes\n' ;;
    set-ntp:)
      visited+="$2"
      # Simulate losing access to the status after a successful write.
      ntp_state=unknown ;;
    *) die '时间同步菜单执行了意外命令' ;;
  esac
}
storage_disks_menu() { visited+=disks; }
system_swap_manage() { visited+=swap; }
system_storage_overview() { visited+=overview; }
users_menu() { visited+=users; }
ssh_client_menu() { visited+=client; }
frp_menu() { visited+=frp; }
security_certificates_menu() { visited+=certificates; }
apps_service_cache_invalidate() { :; }
apps_service_cache_build() { APPS_SERVICE_CACHE_ERROR=0; }
apps_service_inventory_counts() { printf '0|0|0'; }
apps_service_cached_exists() { return 1; }

ntp_state=yes
expect_route navigation_menu falsedisksswap 2 1 2 1 0 0 4 1 2 0 0 0 2>/dev/null
ntp_state=no
expect_route system_time_sync true 1 0 2>/dev/null
ntp_state=unknown
expect_route system_time_sync '' 1 0 2>/dev/null
expect_route system_disk_usage overview 3 0
expect_route navigation_menu clientfrp 4 6 7 2 0 0 0
expect_route navigation_menu users 5 2 0 0
expect_route navigation_menu certificates 7 3 3 0 0 0

detect_ssh_port() { printf '22'; }
ufw() {
  [[ "$*" == $'status\nverbose' ]] || die 'UFW 菜单执行了非状态命令'
  [[ "$firewall_state" != blocked ]] || return 1
  printf 'Status: %s\n' "$firewall_state"
}
security_enable_firewall() { visited+=enable; }
security_firewall_disable() { visited+=disable; }
security_firewall_rule() { visited+="$1"; }
firewall_state=inactive
expect_route security_ufw_manage enableallow 1 4 0
firewall_state=active
expect_route security_ufw_manage disable 1 0
firewall_state=blocked
expect_route security_ufw_manage '' 1 4 0 2>/dev/null

declare -A FRP_CONFIG=()
frp_config_path() { printf '%s/VERSION' "$ROOT_DIR"; }
frp_unit_path() { printf 'keine-frps.service'; }
frp_load() { FRP_CONFIG=([addr]=127.0.0.1 [port]=7000 [proxy_addr]=127.0.0.1 [first]=7100 [last]=7200); }
service_state() { printf 'active'; }
systemctl() { [[ "$1" == is-enabled ]] || die 'FRP 菜单执行了非状态命令'; printf 'enabled'; }
frp_owned() { :; }
frp_sync_runtime() { FRP_CONFIG[active]=0; FRP_CONFIG[boot]=0; }
frp_save() { visited+="${FRP_CONFIG[active]}/${FRP_CONFIG[boot]} "; }
frp_server_menu() { frp_role_menu frps; }
# A runtime change after rendering must not reverse the displayed stop/disable action.
expect_route frp_server_menu '0/0 0/0 ' 1 3 0

service_exists() { [[ "$1" == demo.service ]]; }
unit_properties_snapshot() {
  [[ "$1" == demo.service && "$2" == ActiveState && "$3" == UnitFileState ]] || die '服务详情没有从同一快照读取启停状态'
  if [[ "$unit_state" == unreadable ]]; then return 1; fi
  printf 'ActiveState=%s\nUnitFileState=%s\nDescription=Demo\n' "$unit_state" "$unit_boot"
}
services_apply_action() { visited+="$2 "; }
test_service_menu() { services_select demo.service; }
unit_state=active; unit_boot=disabled
expect_route test_service_menu 'stop enable ' 1 3 0
unit_state=unreadable
expect_route test_service_menu '' 1 2 3 0 2>/dev/null

printf 'PASS: navigation routes and UFW, NTP, FRP controls\n'
