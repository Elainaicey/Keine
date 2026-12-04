#!/usr/bin/env bash

# shellcheck disable=SC2034
# Account databases are changed only by shadow-utils, never restored as whole files.
USER_SUDO_DIR="${KEINE_SUDO_DIR:-/etc/sudoers.d}"
USER_PASSWD_FILE="${KEINE_PASSWD_FILE:-/etc/passwd}"
user_id_valid() { [[ "$1" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; }
user_state_root() { printf '%s/users' "$STATE_ROOT"; }
user_record() {
  local record uid user="$1"
  user_id_valid "$user" || return 1
  record="$(getent passwd "$user")" || return 1
  [[ "$record" != *$'\n'* && "$(awk -F: '{print $1}' <<<"$record")" == "$user" ]] || return 1
  grep -Fxq -- "$record" "$USER_PASSWD_FILE" || { warn '只管理本机账户，远程目录账户保留原生管理。'; return 1; }
  uid="$(awk -F: '{print $3}' <<<"$record")"
  if ! { [[ "$uid" =~ ^[0-9]+$ ]] && (( uid >= 1000 && uid < 65534 )); }; then warn 'root 和系统账户受保护。'; return 1; fi
  [[ $(getent passwd | awk -F: -v uid="$uid" '$3==uid {n++} END{print n+0}') == 1 ]] || return 1
  printf '%s\n' "$record"
}
user_fingerprint() { user_record "$1" | sha256sum | awk '{print $1}'; }
user_shadow_fingerprint() { getent shadow "$1" | sha256sum | awk '{print $1}'; }
user_password_status() { LC_ALL=C passwd -S "$1" | awk 'NR==1{print $2}'; }
user_current_guard() {
  if ! { [[ "$1" != "${SUDO_USER:-}" && "$1" != "$(logname 2>/dev/null || true)" ]]; }; then warn '不能收紧当前登录来源账户的权限。'; return 1; fi
}
user_lock() {
  local directory path
  require_root
  changes_storage_ready || return 1
  directory="$(user_state_root)"
  [[ "$(readlink -m -- "$directory")" == "$directory" ]] || return 1
  (umask 077; mkdir -p -- "$directory") || return 1
  path="$directory/.lock"
  config_file_safe "$path" && [[ ! -f "$path" || "$(stat -c %h "$path")" == 1 ]] || return 1
  command_exists flock || return 1
  exec {USER_LOCK_FD}>"$path" || return 1
  flock -n "$USER_LOCK_FD" || { warn '另一个账户操作正在进行。'; return 1; }
}
user_state_write() (
  local path="$1" content="$2" temporary
  config_file_safe "$path" || return 1
  temporary="$(mktemp "$(user_state_root)/.state.XXXXXX")" || return 1
  trap 'rm -f -- "$temporary"' EXIT
  printf '%s\n' "$content" >"$temporary" && chmod 600 "$temporary" && mv -fT -- "$temporary" "$path"
)
user_state_matches() {
  local path="$1" expected="$2"
  config_file_safe "$path" && [[ -f "$path" && $(stat -c %s "$path") -le 256 && "$(cat -- "$path")" == "$expected" ]]
}
user_sudo_path() { user_id_valid "$1" && printf '%s/90-keine-%s' "$USER_SUDO_DIR" "$1"; }
user_sudo_validate() {
  local parsed path
  path="$(user_sudo_path "$USER_TARGET")" || return 1
  parsed="$(LC_ALL=C visudo -c)" || return 1
  printf '%s\n' "$parsed"
  grep -Fxq -- "$path: parsed OK" <<<"$parsed" || { warn '主 sudoers 未加载这份独立配置。'; return 1; }
  sudo -n -l -U "$USER_TARGET" >/dev/null
}
user_sudo_syntax() { visudo -c; }
user_sudo_restore_guard() {
  local user="${1##*/90-keine-}"
  user_id_valid "$user" && user_current_guard "$user"
}
user_sudo_owned() {
  local path entry
  path="$(user_sudo_path "$1")" || return 1
  config_file_safe "$path" && [[ -f "$path" ]] || return 1
  entry="$(changes_file_entry "$path")"
  [[ -f "$entry/before" && "$(cat "$entry/before")" == absent ]] || return 1
  case "$(changes_file_status "$entry")" in ready|unchanged) ;; *) return 1 ;; esac
  config_project_marker "$path"
}
