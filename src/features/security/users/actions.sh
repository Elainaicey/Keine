#!/usr/bin/env bash
# Shared transaction values are consumed by model callbacks.
# shellcheck disable=SC2034

user_sudo_apply() (
  local user="$1" mode="$2" path payload record USER_TARGET="$1"
  record="$(user_record "$user")" || return 1
  if ! { command_exists sudo && command_exists visudo; }; then warn '需要 sudo 与 visudo，请先安装 sudo。'; return 1; fi
  case "$mode" in password|nopasswd|revoke) ;; *) return 1 ;; esac
  path="$(user_sudo_path "$user")" || return 1
  if [[ -e "$path" || -L "$path" ]]; then user_sudo_owned "$user" || { warn 'sudo 配置无归属记录或已被外部修改。'; return 1; }; fi
  if [[ "$mode" == revoke ]]; then
    user_current_guard "$user" && user_sudo_owned "$user" || return 1
    ui_note '只撤销 keine 授权；sudo 组和其他配置授予的权限保留。'
  else
    if [[ "$mode" == password && "$(user_password_status "$user")" != P ]]; then warn '密码 sudo 需要可用密码，请先设置或解锁密码。'; return 1; fi
    if [[ "$mode" == password && -f "$path" ]] && grep -Fq 'NOPASSWD:' "$path"; then user_current_guard "$user" || return 1; fi
    ui_kv '授权' "$user · $mode · 可执行全部管理员命令"
    ui_note '其他 sudo 规则可能改变认证要求；保存后展示实际权限。'
  fi
  confirm '应用此 sudo 变更？' || return 0
  (( DRY_RUN == 0 )) || { info '将验证并修改独立 sudo 配置。'; return 0; }
  user_lock || return 1
  [[ "$record" == "$(user_record "$user")" ]] || return 1
  visudo -c || return 1
  if [[ "$mode" == revoke ]]; then
    user_sudo_owned "$user" && config_file_restore "$path" user_sudo_syntax || return 1
  else
    [[ ! -e "$path" ]] || user_sudo_owned "$user" || return 1
    payload="$(printf '# Managed by keine\n%s ALL=(ALL:ALL) %s: ALL' "$user" "$([[ "$mode" == password ]] && printf PASSWD || printf NOPASSWD)")"
    config_file_write "$path" 0440 "$payload" user_sudo_validate user_sudo_syntax || return 1
  fi
  audit "action=user-sudo user=$user mode=$mode"
  LC_ALL=C sudo -n -l -U "$user" || true
  ui_success '项目 sudo 配置已更新。'
)
user_create() (
  local user="$1" marker record
  if ! { user_id_valid "$user" && [[ "$user" != root ]]; }; then warn '账户名须为小写字母、数字、下划线或连字符，最多 32 字符。'; return 1; fi
  if getent passwd "$user" >/dev/null || getent group "$user" >/dev/null || [[ -e "/home/$user" || -L "/home/$user" ]]; then warn '账户、同名组或主目录已存在，不接管。'; return 1; fi
  ui_kv '新账户' "$user · /home/$user · /bin/bash"
  ui_note '初始密码锁定，无 sudo。创建后可添加公钥或设置密码。'
  confirm '创建账户？' || return 0
  (( DRY_RUN == 0 )) || { info "将创建 $user。"; return 0; }
  user_lock || return 1
  if getent passwd "$user" >/dev/null || getent group "$user" >/dev/null || [[ -e "/home/$user" || -L "/home/$user" ]]; then return 1; fi
  marker="$(user_state_root)/$user.created"
  [[ ! -e "$marker" && ! -L "$marker" && -x /bin/bash ]] || return 1
  useradd --create-home --user-group --shell /bin/bash -- "$user" || { warn '创建未完成，请检查账户与主目录；未自动删除任何数据。'; return 1; }
  record="$(user_record "$user")" || return 1
  [[ "$(awk -F: '{print $6 ":" $7}' <<<"$record")" == "/home/$user:/bin/bash" ]] || return 1
  user_state_write "$marker" "$(user_fingerprint "$user")" || { warn '账户已创建，但归属记录失败；保留账户供人工处理。'; return 1; }
  audit "action=user-create user=$user"
  ui_success '账户已创建；请配置公钥或密码后验证新登录。'
)
user_root_password() {
  require_root
  ui_note '由系统提示输入新密码。root 能否通过 SSH 使用密码登录仍取决于 SSH 策略。'
  if (( DRY_RUN == 1 )); then
    info '将交互执行 passwd root。'
    return 0
  fi
  confirm '修改 root 的系统密码？' || return 0
  if ! passwd root; then
    warn 'root 密码修改未成功。'
    return 1
  fi
  audit 'action=user-password user=root operation=set'
  ui_success 'root 密码已更新。'
}

user_password() (
  local user="$1" action="$2" record marker expected
  record="$(user_record "$user")" || return 1
  marker="$(user_state_root)/$user.password-lock"
  case "$action" in
    set) ui_note '使用 passwd 交互输入；密码不写入日志。' ;;
    lock) user_current_guard "$user" || return 1
      [[ "$(user_password_status "$user")" == P ]] || { warn '当前不是可用密码状态。'; return 1; }
      ui_note '仅锁定密码，公钥登录和已有会话不受此开关保护。' ;;
    unlock) user_state_matches "$marker" "$(user_shadow_fingerprint "$user")" || { warn '仅解锁本工具锁定且未被外部修改的密码。'; return 1; } ;;
    *) return 1 ;;
  esac
  confirm '应用密码操作？' || return 0
  (( DRY_RUN == 0 )) || { info "将执行密码操作 $action。"; return 0; }
  user_lock || return 1
  [[ "$record" == "$(user_record "$user")" ]] || return 1
  config_file_safe "$marker" || return 1
  case "$action" in
    set) passwd "$user" || return 1; rm -f -- "$marker" || return 1 ;;
    lock)
      [[ "$(user_password_status "$user")" == P && ! -e "$marker" ]] || return 1
      passwd -l "$user" || return 1
      [[ "$(user_password_status "$user")" == L ]] || return 1
      expected="$(user_shadow_fingerprint "$user")" || return 1
      user_state_write "$marker" "$expected" || { warn '密码已锁定，记录失败；请用 passwd 人工恢复。'; return 1; } ;;
    unlock)
      user_state_matches "$marker" "$(user_shadow_fingerprint "$user")" || return 1
      passwd -u "$user" || return 1
      [[ "$(user_password_status "$user")" == P ]] || return 1
      rm -f -- "$marker" || return 1 ;;
  esac
  audit "action=user-password user=$user operation=$action"
  ui_success '密码状态已更新。'
)
user_delete() (
  local user="$1" marker record uid status
  record="$(user_record "$user")" && user_current_guard "$user" || return 1
  marker="$(user_state_root)/$user.created"
  user_state_matches "$marker" "$(user_fingerprint "$user")" || { warn '只删除本工具创建且账户身份未变的用户。'; return 1; }
  if ! { [[ ! -e "$(user_sudo_path "$user")" && ! -L "$(user_sudo_path "$user")" ]]; }; then warn '请先撤销该账户的项目 sudo 授权。'; return 1; fi
  uid="$(awk -F: '{print $3}' <<<"$record")"
  command_exists pgrep || return 1
  status=0; pgrep -u "$uid" >/dev/null || status=$?
  [[ "$status" == 1 ]] || { warn '账户有运行中的进程或无法确认，拒绝删除。'; return 1; }
  if command_exists sudo && sudo -n -l -U "$user" >/dev/null 2>&1; then warn '账户仍有外部 sudo 权限，请先人工核对撤销。'; return 1; fi
  ui_note '删除账户但保留主目录、邮件和其他文件。保留数据仍以原 UID 存在，不自动清理。'
  confirm "删除账户 $user？" || return 0
  (( DRY_RUN == 0 )) || { info "将删除 $user 并保留数据。"; return 0; }
  user_lock || return 1
  [[ "$record" == "$(user_record "$user")" ]] && user_state_matches "$marker" "$(user_fingerprint "$user")" || return 1
  [[ ! -e "$(user_sudo_path "$user")" && ! -L "$(user_sudo_path "$user")" ]] || return 1
  if command_exists sudo && sudo -n -l -U "$user" >/dev/null 2>&1; then return 1; fi
  status=0; pgrep -u "$uid" >/dev/null || status=$?; [[ "$status" == 1 ]] || return 1
  userdel -- "$user" || return 1
  if getent passwd "$user" >/dev/null; then return 1; fi
  rm -f -- "$marker" "$(user_state_root)/$user.password-lock" || return 1
  audit "action=user-delete user=$user data=retained"
  ui_success '账户已删除，数据保留。'
)
