#!/usr/bin/env bash

services_menu() {
  local choice
  while true; do
    ui_page "服务与日志"
    ui_section "运行管理" primary
    ui_item 1 "服务浏览与管理"
    ui_section "日志与排障" primary
    ui_item 2 "系统日志（Journal）"
    ui_item 3 "本次启动错误"
    ui_item 4 "keine 操作记录"
    ui_menu_footer "返回"
    ui_read_choice choice
    case "$choice" in
      1) services_browser || pause; continue ;;
      2) services_journal_info || pause; continue ;;
      3) services_boot_errors || true ;;
      4) services_audit_log ;;
      0) return 0 ;;
      *) warn "请选择菜单中的编号。" ;;
    esac
    pause
  done
}
