#!/usr/bin/env bash

NETWORK_BBR_FILE="${KEINE_BBR_FILE:-/etc/sysctl.d/98-keine-bbr.conf}"

network_bbr_apply_file() {
  [[ -f "$NETWORK_BBR_FILE" ]] || return 0
  if ! grep -Eq '^net.core.default_qdisc[[:space:]]*=[[:space:]]*fq$' "$NETWORK_BBR_FILE" ||
    ! grep -Eq '^net.ipv4.tcp_congestion_control[[:space:]]*=[[:space:]]*bbr$' "$NETWORK_BBR_FILE"; then return 1; fi
  network_sysctl_apply_values net.core.default_qdisc=fq net.ipv4.tcp_congestion_control=bbr
}

network_enable_bbr() {
  if declare -F tuning_strategy_guard >/dev/null; then tuning_strategy_guard || return 1; fi
  local available current payload
  available="$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)"
  current="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || printf '未知')"
  ui_page "启用 BBR" "原生内核能力、独立持久配置与完整基线恢复"
  if [[ -e "$NETWORK_BBR_FILE" ]] && ! config_project_marker "$NETWORK_BBR_FILE"; then
    warn "目标文件不属于项目，拒绝覆盖。"; return 1
  fi
  ui_hint "只设置拥塞算法与默认队列；不更换内核、不重建当前网卡队列，也不加载第三方 sysctl 文件。"
  confirm "启用 BBR，并记录当前拥塞算法与默认队列？" || return 0
  require_root
  if [[ " $available " != *" bbr "* ]] && command_exists modprobe; then
    run modprobe tcp_bbr || true
    (( DRY_RUN == 1 )) || available="$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)"
  fi
  [[ "$DRY_RUN" == 1 || " $available " == *" bbr "* ]] || { warn "当前内核不支持 BBR。"; return 1; }
  payload="$(printf '# Managed by keine\n# Previous: %s\nnet.core.default_qdisc = fq\nnet.ipv4.tcp_congestion_control = bbr\n' "$current")"
  config_file_write "$NETWORK_BBR_FILE" 0644 "$payload" network_bbr_apply_file || return 1
  audit "action=enable-bbr previous=$current"
  (( DRY_RUN == 1 )) || ui_success "BBR 配置操作完成。"
}

network_restore_bbr() {
  if [[ ! -d "$(changes_file_entry "$NETWORK_BBR_FILE")" ||
    ! -d "$(changes_root)/settings/bbr" || ! -d "$(changes_root)/settings/qdisc" ]]; then
    warn "此 BBR 配置没有完整的初始基线，不能猜测原始算法与队列；请先核实历史快照。"; return 1
  fi
  network_sysctl_restore_group "$NETWORK_BBR_FILE" net.core.default_qdisc net.ipv4.tcp_congestion_control
}

network_bbr_manage() {
  local current available managed="否" action
  current="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || printf '未知')"
  available="$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || printf '未知')"
  if [[ -f "$NETWORK_BBR_FILE" ]] &&
    config_project_marker "$NETWORK_BBR_FILE"; then
    managed="是"
  fi
  ui_page "BBR 拥塞控制" "查看内核能力、启用 BBR 或恢复托管配置"
  ui_panel_begin "当前状态"
  if [[ "$current" == "bbr" ]]; then ui_panel_kv "当前算法" "● bbr" "$GREEN"; else ui_panel_kv "当前算法" "● $current" "$YELLOW"; fi
  ui_panel_kv "可用算法" "$available"
  ui_panel_kv "工具托管" "$managed"
  ui_panel_end
  ui_section "操作" "accent"
  ui_action 1 "启用 BBR" "success"
  if [[ "$managed" == "是" ]]; then
    ui_action 2 "恢复系统设置" "warning" "移除工具管理的持久化配置"
  else
    ui_action 2 "恢复系统设置" "muted" "没有工具管理的配置"
  fi
  ui_menu_footer "返回"
  ui_read_choice action
  case "$action" in
    1) network_enable_bbr ;;
    2) network_restore_bbr ;;
    0) return 0 ;;
    *) warn "未知选项"; return 1 ;;
  esac
}

network_address_preference_payload() {
  local mode="$1" path="$2"
  if [[ -f "$path" ]]; then
    awk '
      $0 == "# BEGIN keine" {if (seen || managed) invalid=1; seen=1; managed=1; next}
      $0 == "# END keine" {if (!managed) invalid=1; managed=0; next}
      !managed {print}
      END {if (invalid || managed) exit 1}
    ' "$path" || return 1
  fi
  if [[ "$mode" == 1 ]]; then
    printf '\n# BEGIN keine\nprecedence ::ffff:0:0/96 100\n# END keine\n'
  fi
}

network_set_address_preference() {
  local choice action config=/etc/gai.conf payload fingerprint mode=0644
  ui_page "网络调优 › IP 地址优先级"
  ui_action 1 "优先使用 IPv4" action
  ui_action 2 "移除 keine 的优先级设置" warning "保留文件中其他规则"
  ui_menu_footer "取消"
  ui_read_choice choice
  case "$choice" in
    1) action="设置 IPv4 优先" ;;
    2) action="移除 keine 的优先级设置" ;;
    0) return 0 ;;
    *) warn "请选择菜单中的编号。"; return 1 ;;
  esac
  config_file_safe "$config" || { warn "地址优先级文件不是安全的普通文件。"; return 1; }
  fingerprint="$(changes_fingerprint "$config")" || return 1
  payload="$(network_address_preference_payload "$choice" "$config")" || {
    warn "现有配置的托管标记不完整或重复，请先检查 $config。"; return 1;
  }
  if [[ "$choice" == 2 ]] && { [[ ! -f "$config" ]] || ! grep -Fxq '# BEGIN keine' "$config"; }; then
    info "没有需要移除的 keine 设置。"
    return 0
  fi
  if [[ -f "$config" ]]; then mode="$(stat -c %a -- "$config")" || return 1; fi
  confirm "$action？" || return 0
  require_root
  [[ "$fingerprint" == "$(changes_fingerprint "$config")" ]] || { warn "配置在确认前已变化。"; return 1; }
  config_file_write "$config" "$mode" "$payload" config_no_reload || return 1
  audit "action=set-address-preference mode=$choice"
  (( DRY_RUN == 1 )) || ui_success "$action 完成。"
}
