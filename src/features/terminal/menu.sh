#!/usr/bin/env bash
# 切换与撤销标记由其他领域模块消费。
# shellcheck disable=SC2034

TERMINAL_SWITCHING=0

terminal_installed() {
  if [[ "$1" == oh-my-zsh ]]; then software_oh_my_zsh_installed; else software_prompt_installed "$1"; fi
}

terminal_apply() {
  local provider="$1" user home shell result=0 switch_shell=0 zsh_path
  user="$(software_target_user)"; home="$(software_target_home "$user")"
  require_root
  shell="$(terminal_login_shell "$user")" || { warn "当前登录 Shell 不受支持。"; return 1; }
  if [[ "$provider" == oh-my-zsh || "$provider" == spaceship ]]; then
    if [[ "$shell" != zsh ]]; then
      ui_hint "$provider 只支持 Zsh；写入 .zshrc 不会让 Bash 加载它。"
      confirm "安装和配置成功后，将 $user 的登录 Shell 改为 Zsh？" || return 0
      switch_shell=1
    fi
    package_install zsh || return 1
  fi
  TERMINAL_SWITCHING=1
  if [[ "$provider" == oh-my-zsh ]]; then
    software_install_oh_my_zsh || result=$?
    if (( result == 0 )); then
      software_oh_my_zsh_configure "$user" "$home" || result=1
      (( result != 0 )) || terminal_normalize_zshrc "$home/.zshrc" robbyrussell "$user" || result=1
    fi
  elif terminal_installed "$provider"; then software_activate_prompt "$provider" || result=$?
  else
    case "$provider" in starship) software_install_starship ;; oh-my-posh) software_install_oh_my_posh ;; spaceship) software_install_spaceship ;; *) result=1 ;; esac || result=$?
  fi
  TERMINAL_SWITCHING=0
  if (( result != 0 )); then
    audit "action=terminal-switch user=$user provider=$provider result=$result"
    return "$result"
  fi
  if (( switch_shell == 1 )); then
    zsh_path="$(command -v zsh)" || return 1
    run chsh -s "$zsh_path" "$user" || { warn "引擎已配置，但登录 Shell 切换失败。"; return 1; }
    (( DRY_RUN == 1 )) || [[ "$(terminal_login_shell "$user")" == zsh ]] || return 1
    shell=zsh
  fi
  if (( DRY_RUN == 1 )); then
    info "将为 $user 的 $shell 配置 $provider；预览不会安装或修改配置。"
    return 0
  fi
  terminal_installed "$provider" || { warn "$provider 配置后未通过安装状态验证。"; return 1; }
  if [[ "$provider" != oh-my-zsh ]]; then
    software_prompt_active "$provider" || { warn "$user 的提示符配置未通过验证。"; return 1; }
  fi
  audit "action=terminal-switch user=$user shell=$shell provider=$provider result=0"
  ui_success "已为 $user 的 $shell 配置 $provider；新开该用户的 Shell 后生效。"
  ui_note "当前会话不会自动改变；root 环境可用 sudo -i 或 su - 进入，无需重启 VPS。"
}

terminal_menu() {
  local rows=() record id name _kind _handler project description index choice provider installed version action user home shell result
  while true; do
    mapfile -t rows < <(awk -F '|' '!/^#/ && NF==6' "$CONFIG_DIR/terminal.tsv")
    ui_page "系统管理 › 终端与美化"
    user="$(software_target_user)"; home="$(software_target_home "$user")"
    shell="$(terminal_login_shell "$user" || printf unsupported)"
    ui_kv "配置用户" "$user"
    ui_kv "登录 Shell" "$shell"
    ui_section "Shell 设置" primary
    ui_action S "切换 root 默认 Shell" warning
    ui_section "提示符与美化" primary
    for index in "${!rows[@]}"; do
      IFS='|' read -r id name _kind _handler project description <<<"${rows[$index]}"
      installed="未安装"; version="官方安装"; action="muted"
      if terminal_installed "$id"; then
        installed="已安装"; action="good"
        if [[ "$id" == oh-my-zsh ]]; then version="$(software_oh_my_zsh_version 2>/dev/null || true)"
        else version="$(software_prompt_version "$id" 2>/dev/null || true)"; fi
        if [[ -z "$version" ]]; then installed="需检查"; version="版本未知"; action="warning"; fi
      fi
      if [[ "$id" != oh-my-zsh && "$action" != warning ]] && software_prompt_active "$id"; then installed="已配置 · $shell"; action="primary"; fi
      ui_state_item "$((index + 1))" "$name" "$installed" "$action" "$version"
    done
    ui_section "检查与恢复" primary
    ui_action D "生效诊断" "action"
    ui_action R "恢复原始配置" "warning"
    ui_menu_footer "返回"
    ui_read_choice choice
    case "$choice" in
      0) return 0 ;;
      D|d) terminal_diagnose || true; pause ;;
      R|r) terminal_restore_configuration || true; pause ;;
      S|s)
        ui_kv "root 默认 Shell" "$(getent passwd root | awk -F: '{print $7}')"
        if confirm "将 root 登录 Shell 切换为 Zsh？"; then
          require_root
          if package_install zsh && run chsh -s "$(command -v zsh)" root; then audit "action=terminal-default-shell result=0"
          else warn "登录 Shell 切换未完成。"; fi
        fi
        pause
        ;;
      *)
        if [[ ! "$choice" =~ ^[1-9][0-9]?$ ]] || (( choice > ${#rows[@]} )); then warn "编号无效。"; pause; continue; fi
        record="${rows[$((choice - 1))]}"; IFS='|' read -r provider name _kind _handler project description <<<"$record"
        ui_page "终端配置 / $name" "$description"
        ui_kv "配置用户" "$user"
        ui_kv "官方项目" "$project"; ui_kv "配置文件" "$(terminal_prompt_rc "$provider" "$user" "$home" || printf '不受支持')"
        if [[ "$provider" != oh-my-zsh ]] && software_prompt_managed "$provider"; then ui_kv "安装归属" "项目安装，可更新或删除"
        else ui_kv "安装归属" "原生安装只复用配置；新安装会记录所有权"; fi
        if terminal_installed "$provider"; then ui_action 1 "切换" "success"
        else ui_action 1 "安装并切换" "success"; fi
        ui_action 2 "更新引擎" "action"
        ui_action 3 "移除引擎" "danger" "仅项目安装"
        ui_menu_footer "返回"
        ui_read_choice action
        if [[ "$action" == 1 ]] && confirm "切换到 $name？"; then terminal_apply "$provider" || true; pause
        elif [[ "$action" == 2 ]] && confirm "更新 $name？"; then
          require_root
          result=0
          if [[ "$provider" == oh-my-zsh ]]; then software_update_oh_my_zsh || result=$?; else software_update_prompt "$provider" || result=$?; fi
          audit "action=terminal-update provider=$provider result=$result"; pause
        elif [[ "$action" == 3 ]] && confirm "移除项目安装的 $name？"; then
          require_root
          result=0
          if [[ "$provider" == oh-my-zsh ]]; then software_remove_oh_my_zsh || result=$?; else software_remove_prompt "$provider" || result=$?; fi
          audit "action=terminal-remove provider=$provider result=$result"; pause
        fi
        ;;
    esac
  done
}
