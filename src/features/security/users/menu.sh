#!/usr/bin/env bash
# Shared transaction values are consumed by model callbacks.
# shellcheck disable=SC2034

user_detail() {
  local user="$1" choice record
  while record="$(user_record "$user")"; do
    ui_page "用户 / $user"
    ui_panel_begin '账户信息'
    ui_panel_kv 'UID / GID' "$(awk -F: '{print $3 " / " $4}' <<<"$record")"
    ui_panel_kv '主目录' "$(terminal_safe_text "$(awk -F: '{print $6}' <<<"$record")")"
    ui_panel_kv 'Shell' "$(terminal_safe_text "$(awk -F: '{print $7}' <<<"$record")")"
    ui_panel_kv '密码状态' "$(user_password_status "$user") · P 可用 / L 锁定 / NP 无密码"
    ui_panel_kv '附加组' "$(terminal_safe_text "$(id -nG "$user")")"
    ui_panel_end
    ui_section '登录与密码' primary
    ui_action 1 '管理公钥' action
    ui_action 2 '设置密码' action
    ui_action 3 '锁定密码' warning
    ui_action 4 '解除项目密码锁定' action
    ui_section '管理员权限' primary
    ui_action 5 '查看实际 sudo 权限' action
    ui_action 6 '授予 sudo（需要密码）' warning
    ui_action 7 '授予 sudo（免密码）' danger
    ui_action 8 '撤销项目 sudo 授权' warning
    ui_section '账户移除' warning
    ui_action 9 '删除项目账户（保留数据）' danger
    ui_menu_footer '返回'; ui_read_choice choice
    case "$choice" in
      0) return 0 ;;
      1) ( SECURITY_SSH_USER="$user"; security_ssh_keys_menu ); continue ;;
      2) user_password "$user" set || true ;;
      3) user_password "$user" lock || true ;;
      4) user_password "$user" unlock || true ;;
      5) if command_exists sudo; then LC_ALL=C sudo -n -l -U "$user" || true; else warn 'sudo 未安装。'; fi ;;
      6) user_sudo_apply "$user" password || true ;;
      7) user_sudo_apply "$user" nopasswd || true ;;
      8) user_sudo_apply "$user" revoke || true ;;
      9) user_delete "$user" || true ;;
      *) continue ;;
    esac
    pause
  done
}
users_menu() {
  local choice user _pw uid _gid _gecos home shell
  require_root
  while true; do
    ui_page '安全中心 › 用户与 sudo'
    ui_section 'root 账户' primary
    ui_action 1 '修改 root 密码' warning
    ui_section '普通账户' primary
    while IFS=: read -r user _pw uid _gid _gecos home shell; do
      [[ "$uid" =~ ^[0-9]+$ ]] || continue
      (( uid >= 1000 && uid < 65534 )) || continue
      ui_kv "$(terminal_safe_text "$user")" "$uid · $(terminal_safe_text "$home") · $(terminal_safe_text "$shell")"
    done <"$USER_PASSWD_FILE"
    ui_action 2 '创建普通账户' action
    ui_action 3 '管理已有账户' action
    ui_menu_footer '返回'; ui_read_choice choice
    case "$choice" in
      0) return 0 ;;
      1) user_root_password || true; pause ;;
      2|3)
        user="$(read_input '账户名（0 返回）')"; [[ "$user" != 0 ]] || continue
        if [[ "$choice" == 2 ]]; then user_create "$user" || true; pause
        else user_detail "$user" || { warn '账户不在可管理范围。'; pause; }; fi ;;
      *) warn '请选择菜单中的编号。'; pause ;;
    esac
  done
}
