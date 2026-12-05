#!/usr/bin/env bash

security_menu() {
  local choice
  while true; do
    ui_page "安全中心"
    ui_section "账户与登录" primary
    ui_item 1 "SSH 登录与公钥"
    ui_item 2 "用户与 sudo" "root 密码、普通账户与授权"
    ui_section "访问防护" primary
    ui_item 3 "主机防火墙"
    ui_item 4 "Fail2ban 登录防护"
    ui_section "检查与审计" primary
    ui_item 5 "SSH 登录活动"
    ui_item 6 "公网暴露分析"
    ui_item 7 "安全基线检查"
    ui_menu_footer "返回"
    ui_read_choice choice
    case "$choice" in
      1) security_ssh_manage || pause; continue ;;
      2) users_menu || pause; continue ;;
      3) security_firewall_manage || pause; continue ;;
      4) security_fail2ban || pause; continue ;;
      5) security_auth_center || pause; continue ;;
      6) security_exposure_analysis || true ;;
      7) security_audit || true ;;
      0) return 0 ;;
      *) warn "请选择菜单中的编号。" ;;
    esac
    pause
  done
}
