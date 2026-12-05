#!/usr/bin/env bash

services_format_bytes() {
  local value="${1:-}"
  [[ "$value" =~ ^[0-9]+$ && "$value" != "18446744073709551615" ]] || { printf '—'; return 0; }
  if command_exists numfmt; then
    numfmt --to=iec-i --suffix=B "$value" 2>/dev/null || printf '%s B' "$value"
  else
    printf '%s B' "$value"
  fi
}

services_format_cpu_time() {
  local value="${1:-}"
  [[ "$value" =~ ^[0-9]+$ ]] || { printf '—'; return 0; }
  awk -v nanoseconds="$value" 'BEGIN {
    seconds=nanoseconds/1000000000
    if (seconds < 60) printf "%.2f 秒", seconds
    else if (seconds < 3600) printf "%.1f 分钟", seconds/60
    else printf "%.1f 小时", seconds/3600
  }'
}

services_path_summary() {
  local value="${1:-}" first
  local paths=()
  [[ -n "$value" ]] || { printf '无'; return 0; }
  IFS=' ' read -r -a paths <<<"$value"
  first="${paths[0]:-}"
  if ((${#paths[@]} <= 1)); then
    printf '%s' "$first"
  else
    printf '%s 个 · %s …' "${#paths[@]}" "$first"
  fi
}

services_logs() {
  local service="$1"
  ui_page "$service 日志" "最近 100 条 Journal"
  journalctl -u "$service" -n 100 --no-pager 2>/dev/null || warn "无法读取日志。"
}

services_search() {
  local query service
  ui_hint "关键词仅使用字母、数字、点、短横线、下划线、@、冒号。"
  query="$(read_input "服务关键词" "")"; [[ -n "$query" ]] || return 0
  [[ "$query" =~ ^[a-zA-Z0-9@_.:-]+$ ]] || { warn "关键词格式无效。"; return 1; }
  ui_page "查找 systemd 服务" "$query · 匹配单元名或描述"
  systemctl list-units --all --type=service --no-legend --no-pager 2>/dev/null |
    awk -v query="$query" 'BEGIN{query=tolower(query)} index(tolower($0),query){print "  "$0; found=1} END{if(!found)print "  — 没有匹配的服务"}' |
    sed -n '1,80p'
  ui_menu_footer "返回"
  ui_read_choice service "服务名"
  [[ "$service" == "0" ]] && return 0
  valid_service_name "$service" || { warn "服务名格式无效。"; return 1; }
  services_select "$service"
}

services_apply_action() {
  local unit="$1" verb="$2" label unit_type result snapshot
  valid_service_name "$unit" || { warn "systemd 服务名格式无效。"; return 1; }
  service_exists "$unit" || { warn "没有找到 systemd 服务：$unit"; return 1; }
  case "$verb" in
    start) label="启动" ;;
    stop) label="停止" ;;
    restart) label="重启" ;;
    enable) label="启用开机启动" ;;
    disable) label="禁用开机启动" ;;
    *) warn "不支持的 systemd 操作：$verb"; return 1 ;;
  esac
  confirm "对 $unit 执行「$label」？" || return 0
  require_root
  run systemctl "$verb" "$unit" || { warn "$unit：$label命令执行失败。"; return 1; }
  if [[ "$DRY_RUN" -eq 0 ]]; then
    case "$verb" in
      start|restart)
        snapshot="$(unit_properties_snapshot "$unit" Type Result || true)"
        unit_type="$(unit_snapshot_value "$snapshot" Type 2>/dev/null || true)"
        if [[ "$unit_type" == "oneshot" ]]; then
          result="$(unit_snapshot_value "$snapshot" Result 2>/dev/null || true)"
          [[ "$result" == "success" ]] || { warn "$unit 执行结果不是 success。"; return 1; }
        else
          systemctl is-active --quiet "$unit" || { warn "$unit 操作后仍未运行。"; return 1; }
        fi
        ;;
      stop)
        if systemctl is-active --quiet "$unit"; then warn "$unit 操作后仍在运行。"; return 1; fi
        ;;
      enable)
        systemctl is-enabled --quiet "$unit" || { warn "$unit 尚未启用开机启动。"; return 1; }
        ;;
      disable)
        if systemctl is-enabled --quiet "$unit"; then warn "$unit 仍处于开机启动状态。"; return 1; fi
        ;;
    esac
  fi
  audit "action=systemd-$verb unit=$unit"
  (( DRY_RUN == 1 )) || ui_success "$unit：$label已完成"
}

services_dependencies_view() {
  local service="$1"
  ui_page "服务依赖 / $service" "正向依赖、反向依赖与关键启动链"
  ui_section "该服务依赖" "primary"
  systemctl list-dependencies "$service" --no-pager 2>/dev/null | sed -n '1,100p' || ui_empty "无法读取正向依赖"
  ui_section "依赖该服务" "accent"
  systemctl list-dependencies --reverse "$service" --no-pager 2>/dev/null | sed -n '1,100p' || ui_empty "无法读取反向依赖"
  ui_section "关键启动链" "primary"
  if command_exists systemd-analyze; then
    systemd-analyze critical-chain "$service" --no-pager 2>/dev/null | sed -n '1,80p' || ui_empty "无法读取启动关键链"
  else
    ui_empty "缺少 systemd-analyze"
  fi
}

services_failure_diagnostics() {
  local service="$1" result exit_code exit_status snapshot
  snapshot="$(unit_properties_snapshot "$service" Result ExecMainCode ExecMainStatus || true)"
  result="$(unit_snapshot_value "$snapshot" Result 2>/dev/null || true)"
  exit_code="$(unit_snapshot_value "$snapshot" ExecMainCode 2>/dev/null || true)"
  exit_status="$(unit_snapshot_value "$snapshot" ExecMainStatus 2>/dev/null || true)"
  ui_page "服务诊断 / $service" "退出结果、状态码与本次启动的 warning 以上日志"
  ui_panel_begin "退出信息"
  ui_panel_kv "Result" "${result:-—}" "$([[ "$result" == "success" ]] && printf '%s' "$GREEN" || printf '%s' "$RED")"
  ui_panel_kv "ExecMainCode" "${exit_code:-—}"
  ui_panel_kv "ExecMainStatus" "${exit_status:-—}"
  ui_panel_end
  ui_section "本次启动相关日志" "accent"
  journalctl -u "$service" -b -p warning --no-pager -n 100 2>/dev/null || ui_empty "没有可显示的警告日志"
}

services_select() {
  local service="${1:-}" action state enabled snapshot property value toggle boot_toggle state_style state_color
  local -A properties=()
  local -a fields=(ActiveState UnitFileState Description SubState MainPID NRestarts ActiveEnterTimestamp
    MemoryCurrent TasksCurrent CPUUsageNSec Result ExecMainStatus FragmentPath DropInPaths)
  if [[ -z "$service" ]]; then
    service="$(read_input "systemd 服务名（例如 nginx.service）" "")"
  fi
  [[ -n "$service" ]] || return 0
  valid_service_name "$service" || { warn "服务名格式无效。"; return 1; }
  service_exists "$service" || { warn "没有找到服务：$service"; return 1; }
  while true; do
    properties=()
    if snapshot="$(unit_properties_snapshot "$service" "${fields[@]}")"; then
      while IFS='=' read -r property value; do
        [[ "$property" =~ ^[A-Za-z][A-Za-z0-9]*$ ]] || continue
        properties["$property"]="$value"
      done <<<"$snapshot"
    fi
    state="${properties[ActiveState]:-未知}"
    enabled="${properties[UnitFileState]:-未知}"
    state_style=warning
    case "$state" in active) state_style=success ;; failed) state_style=danger ;; esac

    ui_page "服务与日志 › $service"
    ui_context "$(terminal_safe_text "${properties[Description]:-$service}")"
    ui_panel_begin "运行状态"
    ui_color_for_state "$state_style" state_color
    ui_panel_kv "状态" "● $state / ${properties[SubState]:-—}" "$state_color"
    ui_panel_kv "开机策略" "$enabled"
    ui_panel_kv "PID / 重启次数" "${properties[MainPID]:-—} / ${properties[NRestarts]:-—}"
    ui_panel_end
    ui_section "运行控制" primary
    toggle=""; boot_toggle=""
    case "$state" in
      active|activating|reloading) toggle=stop; ui_action 1 "停止服务" warning ;;
      inactive|failed) toggle=start; ui_action 1 "启动服务" success ;;
      *) ui_hint "暂时无法确认可用的启停操作。" ;;
    esac
    [[ "$state" != active ]] || ui_action 2 "重启服务" warning
    case "$enabled" in
      enabled) boot_toggle=disable; ui_action 3 "禁用开机启动" warning ;;
      disabled) boot_toggle=enable; ui_action 3 "启用开机启动" success ;;
      *) ui_hint "当前单元的开机策略由 systemd 管理。" ;;
    esac
    ui_section "状态与诊断" primary
    ui_action 4 "状态与资源详情" action
    ui_action 5 "最近日志" action
    ui_action 6 "依赖与启动链" action
    ui_action 7 "失败诊断" action
    ui_action R "刷新状态" accent
    ui_menu_footer "返回"
    ui_read_choice action
    case "$action" in
      0) return 0 ;;
      R|r) continue ;;
      1)
        if [[ -n "$toggle" ]]; then services_apply_action "$service" "$toggle" || true
        else warn "当前状态没有可用的启停操作。"; fi
        ;;
      2)
        if [[ "$state" == active ]]; then services_apply_action "$service" restart || true
        else warn "请先启动服务。"; fi
        ;;
      3)
        if [[ -n "$boot_toggle" ]]; then services_apply_action "$service" "$boot_toggle" || true
        else warn "此单元当前不能切换开机策略。"; fi
        ;;
      4)
        ui_page "服务与日志 › 状态与资源" "$service"
        ui_panel_begin "资源与配置"
        ui_panel_kv "进入状态时间" "${properties[ActiveEnterTimestamp]:-—}"
        ui_panel_kv "当前内存" "$(services_format_bytes "${properties[MemoryCurrent]:-}")"
        ui_panel_kv "累计 CPU" "$(services_format_cpu_time "${properties[CPUUsageNSec]:-}")"
        ui_panel_kv "任务数量" "${properties[TasksCurrent]:-—}"
        ui_panel_kv "执行结果" "${properties[Result]:-—} · ${properties[ExecMainStatus]:-—}"
        ui_panel_kv "Unit 文件" "$(terminal_safe_text "${properties[FragmentPath]:-—}")"
        ui_panel_kv "Drop-in" "$(terminal_safe_text "$(services_path_summary "${properties[DropInPaths]:-}")")"
        ui_panel_end
        systemctl status "$service" --no-pager || true
        ;;
      5) services_logs "$service" ;;
      6) services_dependencies_view "$service" ;;
      7) services_failure_diagnostics "$service" ;;
      *) warn "请选择已显示的操作。" ;;
    esac
    pause
  done
}
