#!/usr/bin/env bash

navigation_home() {
  local options=()
  [[ "$DRY_RUN" -eq 0 ]] || options+=(--dry-run)
  [[ "$NO_COLOR" -eq 0 ]] || options+=(--no-color)
  [[ -r "$ROOT_DIR/bin/keine" ]] || die "无法打开首页：命令入口不存在。"
  # 替换当前进程，结束整个子菜单调用链；不递归叠加首页或遗留后台进程。
  exec "$BASH" "$ROOT_DIR/bin/keine" "${options[@]}" menu
}

navigation_dispatch() {
  # 目录仅声明展示内容；执行目标必须进入白名单，不能 eval 配置或远端文本。
  case "$1" in
    dashboard_menu) dashboard_menu ;;
    system_menu) system_menu ;;
    network_menu) network_menu ;;
    security_menu) security_menu ;;
    services_menu) services_menu ;;
    software_catalog_menu) software_catalog_menu ;;
    apps_menu) apps_menu ;;
    recovery_menu) recovery_menu ;;
    toolkit_menu) toolkit_menu ;;
    *) warn "菜单没有已注册的执行目标：$1"; return 1 ;;
  esac
}

navigation_menu() {
  local choice number _id section title handler hint previous
  local -a numbers=()
  local -A sections=() titles=() handlers=() hints=()
  platform_detect
  while IFS='|' read -r number _id section title handler hint; do
    [[ "$number" =~ ^[1-9][0-9]{0,2}$ && -n "$title" && -n "$handler" ]] || continue
    numbers+=("$number")
    sections[$number]="$section"; titles[$number]="$title"
    handlers[$number]="$handler"; hints[$number]="$hint"
  done <"$CONFIG_DIR/navigation.tsv"
  ((${#numbers[@]} > 0)) || die "首页菜单配置为空。"
  while true; do
    ui_banner
    ui_context "$OS_NAME · $ARCH · ${MEMORY_MB} MB RAM"
    previous=""
    for number in "${numbers[@]}"; do
      section="${sections[$number]}"
      if [[ "$section" != "$previous" ]]; then
        ui_section "$section" primary
        previous="$section"
      fi
      ui_action "$number" "${titles[$number]}" action "${hints[$number]}"
    done
    ui_menu_footer "退出"
    ui_read_choice choice
    [[ "$choice" != 0 ]] || return 0
    if [[ "$choice" =~ ^[1-9][0-9]{0,2}$ ]] && [[ -n "${handlers[$choice]:-}" ]]; then
      navigation_dispatch "${handlers[$choice]}" || pause
    else
      warn "请选择菜单中的编号。"
      pause
    fi
  done
}
