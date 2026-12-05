#!/usr/bin/env bash

toolkit_menu() {
  local choice
  while true; do
    ui_page "项目管理"
    ui_section "更新与维护" primary
    ui_action 1 "更新 keine" "success"
    ui_action 2 "运行环境与完整性" "action"
    ui_action 3 "项目与安装信息" "action"
    ui_section "移除项目" "warning"
    ui_action 4 "卸载项目" "danger" "可先撤销有记录的系统变更"
    ui_menu_footer "返回"
    ui_read_choice choice
    case "$choice" in
      1) toolkit_self_update menu || true; pause ;;
      2) toolkit_doctor; pause ;;
      3) toolkit_about; pause ;;
      4) toolkit_uninstall || true ;;
      0) return 0 ;;
      *) warn "请选择菜单中的编号。"; pause ;;
    esac
  done
}
