#!/usr/bin/env bash

dashboard_menu() {
  local choice
  while true; do
    dashboard_show
    ui_section "常用入口" primary
    ui_item 1 "故障快速排查"
    ui_item 2 "服务管理"
    ui_item 3 "系统更新"
    ui_item 4 "公网暴露分析"
    ui_item 5 "备份与恢复"
    ui_action R "刷新总览" accent
    ui_menu_footer "返回"
    ui_read_choice choice
    case "$choice" in
      1) system_triage || pause ;;
      2) services_browser || pause ;;
      3) system_update_menu || pause ;;
      4) security_exposure_analysis || true; pause ;;
      5) recovery_menu || pause ;;
      R|r) continue ;;
      0) return 0 ;;
      *) warn "请选择菜单中的编号。"; pause ;;
    esac
  done
}
