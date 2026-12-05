#!/usr/bin/env bash

docker_menu() {
  local choice
  while true; do
    apps_service_cache_build
    ui_page "应用与容器 › Docker"
    if ! command_exists docker; then
      ui_empty "Docker 未安装"
      ui_action 1 "安装 Docker" "success"
      ui_menu_footer "返回"
      ui_read_choice choice
      case "$choice" in
        1) catalog_item_menu docker || pause; apps_service_cache_invalidate ;;
        0) return 0 ;;
        *) warn "请选择菜单中的编号。"; pause ;;
      esac
      continue
    fi
    ui_kv "服务快照" "$(apps_service_cached_state docker.service)"
    ui_hint "容器发布端口可能绕过 UFW。"
    ui_section "容器与 Compose" primary
    ui_item 1 "Compose 项目管理"
    ui_item 2 "管理容器"
    ui_item 3 "容器列表"
    ui_section "状态与诊断" primary
    ui_item 4 "Docker 概览"
    ui_item 5 "Docker 健康检查"
    ui_item 6 "容器资源"
    ui_action R "刷新服务状态" accent
    ui_section "镜像与数据" primary
    ui_item 7 "镜像列表"
    ui_item 8 "存储卷与网络"
    ui_item 9 "卷备份"
    ui_action 10 "安全清理" warning
    ui_menu_footer "返回"
    ui_read_choice choice
    case "$choice" in
      1) docker_compose_manage "" || pause; continue ;;
      2) docker_container_action || pause; continue ;;
      3) docker_containers || true ;;
      4) docker_overview || true ;;
      5) docker_health || true ;;
      6) docker_resources || true ;;
      7) docker_images || true ;;
      8) docker_storage || true ;;
      9) docker_volume_backups_menu; continue ;;
      10) docker_cleanup || true ;;
      R|r) apps_service_cache_invalidate; continue ;;
      0) return 0 ;;
      *) warn "请选择已显示的操作。" ;;
    esac
    pause
  done
}
