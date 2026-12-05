#!/usr/bin/env bash

system_basic_menu() {
  local choice
  while true; do
    ui_page "系统管理 › 基础设置"
    ui_section "主机与时间" primary
    ui_item 1 "主机名"
    ui_item 2 "时间同步"
    ui_item 3 "系统时区"
    ui_section "终端" primary
    ui_item 4 "终端与美化"
    ui_menu_footer "返回"
    ui_read_choice choice
    case "$choice" in
      1) system_set_hostname || true ;;
      2) system_time_sync || pause; continue ;;
      3) system_set_timezone || true ;;
      4) terminal_menu || pause; continue ;;
      0) return 0 ;;
      *) warn "请选择菜单中的编号。" ;;
    esac
    pause
  done
}

system_diagnostics_menu() {
  local choice
  while true; do
    ui_page "系统管理 › 系统诊断"
    ui_item 1 "故障快速排查"
    ui_item 2 "资源压力分析"
    ui_item 3 "重启与内核状态"
    ui_menu_footer "返回"
    ui_read_choice choice
    case "$choice" in
      1) system_triage || pause; continue ;;
      2) system_pressure || true ;;
      3) system_reboot_status || true ;;
      0) return 0 ;;
      *) warn "请选择菜单中的编号。" ;;
    esac
    pause
  done
}

system_menu() {
  local choice
  while true; do
    ui_page "系统管理"
    ui_section "设置与维护" primary
    ui_item 1 "基础设置" "主机名、时间、终端"
    ui_item 2 "系统更新"
    ui_item 3 "软件包维护" "APT 健康、依赖与 hold"
    ui_section "资源与诊断" primary
    ui_item 4 "存储与磁盘" "挂载、扩容、Swap 与占用"
    ui_item 5 "进程与资源"
    ui_item 6 "系统诊断" "故障排查、资源压力与内核"
    ui_menu_footer "返回"
    ui_read_choice choice
    case "$choice" in
      1) system_basic_menu ;;
      2) system_update_menu || pause ;;
      3) system_package_health || pause ;;
      4) system_disk_usage || pause ;;
      5) system_processes || pause ;;
      6) system_diagnostics_menu ;;
      0) return 0 ;;
      *) warn "请选择菜单中的编号。"; pause ;;
    esac
  done
}
