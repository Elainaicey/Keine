#!/usr/bin/env bash
# No real account/password/sudo operations; only isolated fixtures.
# shellcheck disable=SC2034,SC2317,SC2329
set -Eeuo pipefail
IFS=$'\n\t'
umask 077
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
user_test_root="$(mktemp -d)"
trap 'rm -rf -- "$user_test_root"' EXIT
KEINE_STATE_ROOT="$user_test_root/keine-state"
KEINE_SUDO_DIR="$user_test_root/sudoers.d"
KEINE_PASSWD_FILE="$user_test_root/passwd"
. "$ROOT_DIR/src/core/runtime.sh"
. "$ROOT_DIR/src/core/validation.sh"
. "$ROOT_DIR/src/core/ui.sh"
. "$ROOT_DIR/src/core/changes.sh"
. "$ROOT_DIR/src/core/configuration.sh"
. "$ROOT_DIR/src/features/security/users.sh"
. "$ROOT_DIR/src/features/recovery.sh"
CHANGES_ENABLED=1
require_root() { :; }
confirm() { :; }
audit() { :; }
flock() { :; }
logname() { printf other; }
getent() {
  case "$1" in
    passwd) if [[ $# == 1 ]]; then cat "$USER_PASSWD_FILE"; else awk -F: -v u="$2" '$1==u {print;found=1} END{exit !found}' "$USER_PASSWD_FILE"; fi ;;
    shadow) grep -q "^$2:" "$USER_PASSWD_FILE" || return 2; printf '%s:%s:20000:0:99999:7:::\n' "$2" "$(cat "$user_test_root/password")" ;;
    group) return 2 ;;
  esac
}
printf 'root:x:0:0::/root:/bin/bash\nworker:x:1001:1001::/home/worker:/bin/bash\n' >"$USER_PASSWD_FILE"
printf 'P' >"$user_test_root/password"
useradd() { printf '%s:x:1002:1002::/home/%s:/bin/bash\n' "${*: -1}" "${*: -1}" >>"$USER_PASSWD_FILE"; printf 'create\n' >>"$user_test_root/actions"; }
userdel() { [[ "$*" != *'-r'* ]] || die '删除账户不应删除数据'; awk -F: -v u="${*: -1}" '$1!=u' "$USER_PASSWD_FILE" >"$user_test_root/next"; mv "$user_test_root/next" "$USER_PASSWD_FILE"; }
passwd() {
  case "$1" in
    -S) printf '%s %s 2026-01-01 0 99999 7 -1\n' "$2" "$(cat "$user_test_root/password")" ;;
    -l) printf 'L' >"$user_test_root/password" ;;
    -u) printf 'P' >"$user_test_root/password" ;;
    *) printf 'P' >"$user_test_root/password" ;;
  esac
}
pgrep() { [[ "${test_busy:-0}" == 1 ]]; }
visudo() {
  local n
  n="$(cat "$user_test_root/visudo-count" 2>/dev/null || printf 0)"; n=$((n+1)); printf '%s' "$n" >"$user_test_root/visudo-count"
  [[ "${test_visudo_fail_at:-0}" != "$n" ]] || return 1
  if [[ "${test_include:-1}" == 1 ]]; then
    local f
    for f in "$USER_SUDO_DIR"/*; do [[ -f "$f" ]] && printf '%s: parsed OK\n' "$f"; done
  fi
  return 0
}
sudo() { [[ -f "$(user_sudo_path "${*: -1}")" || "${test_external_sudo:-0}" == 1 ]]; }
for bad in root nobody '../worker' 'worker;id'; do if user_record "$bad" >/dev/null 2>&1; then die '接受系统或非法账户'; fi; done
user_record worker >/dev/null

(
  confirm() { [[ "$allow_change" == yes ]]; }
  passwd() {
    [[ $# == 1 && "$1" == root ]] || die '密码入口操作了错误的账户'
    calls=$((calls + 1))
    return "$passwd_status"
  }
  audit() { audit_entry="$*"; }
  calls=0
  passwd_status=0
  audit_entry=''

  allow_change=yes
  DRY_RUN=1
  user_root_password
  DRY_RUN=0
  allow_change=no
  user_root_password
  [[ "$calls" == 0 && -z "$audit_entry" ]] || die '预览或取消后执行了密码修改'

  allow_change=yes
  passwd_status=1
  if user_root_password; then die 'passwd 失败却报告成功'; fi
  [[ "$calls" == 1 && -z "$audit_entry" ]] || die '失败后记录了成功操作'

  passwd_status=0
  menu_reads=0
  ui_read_choice() {
    menu_reads=$((menu_reads + 1))
    if (( menu_reads == 1 )); then printf -v "$1" 1; else printf -v "$1" 0; fi
  }
  pause() { :; }
  users_menu
  [[ "$calls" == 2 && "$audit_entry" == 'action=user-password user=root operation=set' ]] || die '菜单未完成 root 密码修改'
) >/dev/null

DRY_RUN=1
user_create newuser >/dev/null
user_sudo_apply worker password >/dev/null
[[ ! -e "$STATE_ROOT" && ! -e "$USER_SUDO_DIR" && ! -e "$user_test_root/actions" ]] || die '预览修改账户或配置'
DRY_RUN=0
user_create newuser >/dev/null
user_state_matches "$(user_state_root)/newuser.created" "$(user_fingerprint newuser)" || die '缺少新账户归属记录'
user_sudo_apply worker password >/dev/null
sudo_path="$(user_sudo_path worker)"
grep -Fxq 'worker ALL=(ALL:ALL) PASSWD: ALL' "$sudo_path" || die '密码 sudo 配置错误'
original="$(cat "$sudo_path")"
printf 0 >"$user_test_root/visudo-count"; test_visudo_fail_at=2
if user_sudo_apply worker nopasswd >/dev/null 2>&1; then die '忽略 sudo 应用验证失败'; fi
[[ "$(cat "$sudo_path")" == "$original" ]] || die 'sudo 失败未回退'
unset test_visudo_fail_at
chmod u+w "$sudo_path"
printf '# external\n' >>"$sudo_path"
chmod 440 "$sudo_path"
if user_sudo_apply worker nopasswd >/dev/null 2>&1; then die '覆盖外部 sudo 修改'; fi
chmod u+w "$sudo_path"
sed -i '/^# external$/d' "$sudo_path"
chmod 440 "$sudo_path"
SUDO_USER=worker
if user_sudo_apply worker revoke >/dev/null 2>&1; then die '撤销当前登录账户权限'; fi
if recovery_restore_file "$(changes_file_entry "$sudo_path")" >/dev/null 2>&1; then die '恢复中心撤销了当前登录账户权限'; fi
unset SUDO_USER
user_sudo_apply worker revoke >/dev/null
[[ ! -e "$sudo_path" ]] || die '未撤销项目 sudo 文件'
test_include=0
if user_sudo_apply worker password >/dev/null 2>&1; then die '把未加载配置当作有效 sudo'; fi
[[ ! -e "$sudo_path" ]] || die '未加载配置没有回退'
unset test_include
user_sudo_apply worker nopasswd >/dev/null
SUDO_USER=worker
if user_sudo_apply worker password >/dev/null 2>&1; then die '收紧当前登录账户 sudo 认证'; fi
unset SUDO_USER
recovery_restore_file "$(changes_file_entry "$sudo_path")" >/dev/null
[[ ! -e "$sudo_path" ]] || die '恢复中心未撤销 sudo'
user_password worker lock >/dev/null
[[ "$(user_password_status worker)" == L ]] || die '密码未锁定'
printf 'externally-changed' >"$user_test_root/password"
if user_password worker unlock >/dev/null 2>&1; then die '解锁外部修改的密码'; fi
printf L >"$user_test_root/password"
user_password worker unlock >/dev/null
[[ "$(user_password_status worker)" == P ]] || die '未解除项目锁定'
if user_delete worker >/dev/null 2>&1; then die '删除了外部账户'; fi
test_busy=1
if user_delete newuser >/dev/null 2>&1; then die '删除有进程的用户'; fi
unset test_busy
user_delete newuser >/dev/null
if getent passwd newuser >/dev/null; then die '账户未删除'; fi
printf 'PASS: users, sudo validation, ownership and password controls\n'
