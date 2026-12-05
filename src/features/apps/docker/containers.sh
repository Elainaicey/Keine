#!/usr/bin/env bash

docker_cleanup() {
  docker_require || return 1
  ui_page "Docker 安全清理" "清理未使用对象，但始终保留存储卷"
  docker_query system df || return 1
  ui_note "只清理已停止容器、未使用网络、悬空镜像和构建缓存；不会删除存储卷。"
  confirm "执行 docker system prune？" || return 0
  require_root
  run docker system prune -f || { warn "Docker 清理失败。"; return 1; }
  audit "action=docker-prune volumes=false"
  ui_success "Docker 未使用对象清理完成，存储卷已保留"
}

docker_container_action() {
  docker_require || return 1
  local target container_id="" name action state health restart_policy image created pid expected snapshot refresh=1
  local verb label policy
  local -A verbs=()
  target="$(read_input "容器名称或 ID" "")"
  [[ -n "$target" ]] || return 0
  docker_container_ref_valid "$target" || { warn "容器名称或 ID 格式无效。"; return 1; }
  while true; do
    if (( refresh == 1 )); then
      snapshot="$(runtime_with_timeout 5 docker container inspect --format '{{.Id}}|{{.Name}}|{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}未配置{{end}}|{{.HostConfig.RestartPolicy.Name}}|{{.Config.Image}}|{{.Created}}|{{.State.Pid}}' "${container_id:-$target}" 2>/dev/null)" || {
        warn "无法读取容器 $target。它可能已移除，或查询失败。"; return 1;
      }
      IFS='|' read -r container_id name state health restart_policy image created pid <<<"$snapshot"
      [[ "$container_id" =~ ^[0-9a-f]{64}$ ]] || { warn "Docker 未返回有效的容器 ID。"; return 1; }
      name="${name#/}"
      created="${created%%.*}"
      refresh=0
    fi

    ui_page "Docker › ${name:-$target}"
    ui_panel_begin "运行状态"
    if [[ "$state" == running ]]; then ui_panel_kv "状态" "● 运行中" "$GREEN"
    else ui_panel_kv "状态" "● $state" "$YELLOW"; fi
    ui_panel_kv "健康检查" "$health"
    ui_panel_kv "重启策略" "${restart_policy:-no}"
    ui_panel_kv "镜像" "${image:-未知}"
    ui_panel_kv "进程 PID" "${pid:-—}"
    ui_panel_kv "创建时间" "${created:-未知}"
    ui_panel_end

    ui_section "运行控制" primary
    verbs=()
    case "$state" in
      running)
        verbs[1]=stop; verbs[2]=restart; verbs[3]=pause
        ui_action 1 "停止容器" warning
        ui_action 2 "重启容器" warning
        ui_action 3 "暂停容器" warning
        ;;
      paused)
        verbs[1]=unpause
        ui_action 1 "恢复容器运行" success
        ;;
      created|exited)
        verbs[1]=start
        ui_action 1 "启动容器" success
        ;;
      *) ui_hint "请刷新运行状态后再操作。" ;;
    esac
    ui_action 4 "修改重启策略" action
    ui_section "日志与资源" primary
    ui_action 5 "最近日志" action
    ui_action 6 "资源快照" action
    ui_action 7 "端口与挂载" action
    ui_action 8 "完整检查信息" action
    ui_action R "刷新容器状态" accent
    ui_menu_footer "返回"
    ui_read_choice action
    case "$action" in
      0) return 0 ;;
      R|r) refresh=1; continue ;;
      1|2|3)
        verb="${verbs[$action]:-}"
        case "$verb" in
          start) label="启动"; expected=running ;;
          stop) label="停止"; expected=exited ;;
          restart) label="重启"; expected=running ;;
          pause) label="暂停"; expected=paused ;;
          unpause) label="恢复"; expected=running ;;
          *) warn "此操作不适用于当前容器状态。"; pause; continue ;;
        esac
        confirm "${label}容器 ${name:-$target}？" || continue
        require_root
        refresh=1
        run docker "$verb" "$container_id" || { warn "容器${label}失败。"; pause; continue; }
        if (( DRY_RUN == 0 )); then
          state="$(runtime_with_timeout 5 docker container inspect --format '{{.State.Status}}' "$container_id" 2>/dev/null || true)"
          [[ "$state" == "$expected" ]] || { warn "操作后状态为 ${state:-未知}，预期为 $expected。"; pause; continue; }
          audit "action=docker-$verb id=$container_id"
          ui_success "容器${label}成功。"
        fi
        ;;
      4)
        ui_page "Docker › 容器重启策略" "${name:-$target} · 当前策略 ${restart_policy:-no}"
        ui_action 1 "不自动重启" action "no"
        ui_action 2 "失败时重启" action "on-failure"
        ui_action 3 "除非手动停止" action "unless-stopped"
        ui_action 4 "始终重启" warning "always"
        ui_menu_footer "取消"
        ui_read_choice action
        case "$action" in
          0) continue ;;
          1) policy=no ;;
          2) policy=on-failure ;;
          3) policy=unless-stopped ;;
          4) policy=always ;;
          *) warn "请选择菜单中的编号。"; pause; continue ;;
        esac
        if [[ "$policy" == "$restart_policy" ]]; then info "容器已经使用此策略。"; pause; continue; fi
        confirm "将容器 ${name:-$target} 的重启策略设为 $policy？" || continue
        require_root
        refresh=1
        run docker update --restart "$policy" "$container_id" || { warn "重启策略更新失败。"; pause; continue; }
        if (( DRY_RUN == 0 )); then
          restart_policy="$(runtime_with_timeout 5 docker container inspect --format '{{.HostConfig.RestartPolicy.Name}}' "$container_id" 2>/dev/null || true)"
          [[ "$restart_policy" == "$policy" ]] || { warn "更新后策略为 ${restart_policy:-未知}，预期为 $policy。"; pause; continue; }
          audit "action=docker-restart-policy id=$container_id policy=$policy"
          ui_success "容器重启策略已更新。"
        fi
        ;;
      5) runtime_with_timeout 5 docker logs --tail 150 "$container_id" 2>&1 || warn "读取日志失败或超时。" ;;
      6) runtime_with_timeout 8 docker stats --no-stream "$container_id" || warn "资源采样失败或超时。" ;;
      7)
        ui_page "Docker › 端口与挂载" "${name:-$target}"
        ui_section "发布端口" primary
        runtime_with_timeout 5 docker port "$container_id" 2>/dev/null || warn "无法读取发布端口。"
        ui_section "挂载" primary
        runtime_with_timeout 5 docker container inspect --format '{{range .Mounts}}{{.Type}}: {{.Source}} → {{.Destination}}{{println}}{{end}}' "$container_id" 2>/dev/null | sed '/^$/d' || warn "挂载查询失败。"
        ;;
      8) runtime_with_timeout 5 docker container inspect "$container_id" || warn "读取检查信息失败或超时。" ;;
      *) warn "请选择已显示的操作。" ;;
    esac
    pause
  done
}
