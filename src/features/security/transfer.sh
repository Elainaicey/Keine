#!/usr/bin/env bash

transfer_path_valid() {
  local path="${1%/}" purpose="$2"
  safe_managed_path "$path" || return 1
  [[ "$path" =~ ^/[a-zA-Z0-9_./[:space:]-]+$ && "$path" != *[[:cntrl:]]* ]] || return 1
  if [[ "$purpose" == destination ]]; then
    case "$path" in /root/*|/home/*|/srv/*|/mnt/*|/opt/*|/var/backups/*) ;; *) return 1 ;; esac
  fi
}
transfer_local_safe() {
  local path="${1%/}" direction="$2"
  [[ "$(readlink -m -- "$path")" == "$path" && ! -L "$path" ]] || return 1
  if [[ "$direction" == push ]]; then [[ -f "$path" || -d "$path" ]]
  else [[ -d "$path" ]]; fi
}
transfer_run() (
  local id="$1" direction="$2" local_path="$3" remote_path="$4" policy="$5"
  local profile expected host endpoint source destination temporary='' ssh_command result=0
  local -a arguments=()
  require_root
  case "$direction:$policy" in push:skip|pull:skip|push:update|pull:update) ;; *) return 1 ;; esac
  if [[ "$direction" == push ]]; then
    transfer_path_valid "$local_path" source && transfer_path_valid "$remote_path" destination || return 1
  else transfer_path_valid "$remote_path" source && transfer_path_valid "$local_path" destination || return 1; fi
  transfer_local_safe "$local_path" "$direction" || { warn '本地来源须存在，接收目录须已创建，路径不能含符号链接。'; return 1; }
  if ! { ssh_client_load "$id" && ssh_client_options; }; then warn 'SSH 连接或密钥无效。'; return 1; fi
  profile="$(ssh_client_root)/profiles/$id.conf"; expected="$(changes_fingerprint "$profile")"
  host="${SSH_CLIENT[host]}"; [[ "$host" != *:* ]] || host="[$host]"
  endpoint="${SSH_CLIENT[user]}@$host"
  if [[ "$direction" == push ]]; then source="$local_path"; destination="$endpoint:${remote_path%/}/"
  else source="$endpoint:$remote_path"; destination="${local_path%/}/"; fi
  ui_kv '来源' "$source"; ui_kv '接收目录' "$destination"
  ui_kv '同名文件' "$([[ "$policy" == skip ]] && printf 跳过 || printf 更新覆盖)"
  ui_note '目录来源末尾 / 表示仅复制内容；不删除目标多余文件，不复制链接或特殊设备。'
  (( DRY_RUN == 0 )) || { info '预览模式不连接远端或传输数据。'; return 0; }
  if ! { command_exists rsync && command_exists ssh; }; then warn '本机和远端均需安装 rsync，本机还需 OpenSSH 客户端。'; return 1; fi
  umask 077
  temporary="$(mktemp -d /tmp/keine-transfer.XXXXXX)" || return 1
  trap 'rm -f -- "$temporary/ssh"; rmdir -- "$temporary"' EXIT
  trap 'exit 130' INT; trap 'exit 143' TERM HUP
  ssh_command="$(command -v ssh)" || return 1
  { printf '#!/bin/bash\nexec '; printf '%q ' "$ssh_command" "${SSH_CLIENT_OPTIONS[@]}"; printf '"$@"\n'; } >"$temporary/ssh" || return 1
  chmod 700 "$temporary/ssh" || return 1
  arguments=(-r -t --omit-dir-times --no-perms --no-owner --no-group --no-links --no-devices --no-specials
    --protect-args --itemize-changes --human-readable --timeout=60 -e "$temporary/ssh")
  [[ "$policy" != skip ]] || arguments+=(--ignore-existing)
  ui_section '传输计划（连接远端，只读比较）' primary
  rsync "${arguments[@]}" --dry-run -- "$source" "$destination" || { warn '预览失败，未执行传输。检查远端目录权限与 rsync 是否可用。'; return 1; }
  ui_note '计划为当前快照；执行期间文件仍可能变化。数据库请先导出或停写，普通复制不保证应用一致性。'
  confirm '按上述计划传输？' || return 0
  if ! { [[ "$expected" == "$(changes_fingerprint "$profile")" ]] && transfer_local_safe "$local_path" "$direction"; }; then warn '连接或本地路径已变化，请重新预览。'; return 1; fi
  rsync "${arguments[@]}" --info=progress2 --stats -- "$source" "$destination" || result=$?
  if (( result != 0 )); then warn "传输未完整完成（$result）；已完成的文件保留，重新预览后可重试。"; return "$result"; fi
  audit "action=ssh-transfer connection=$id direction=$direction policy=$policy"
  ui_success 'rsync 报告传输完成；目标文件保留，不纳入卸载或配置撤销。'
)
transfer_menu() {
  local choice id local_path remote_path policy
  require_root
  ssh_client_root >/dev/null || return 1
  while true; do
    ui_page '服务器间文件传输'
    ui_note '复用 SSH 出站连接；本机 root，远端使用连接中配置的账户。'
    ssh_client_list
    ui_section '传输操作' primary
    ui_action 1 '上传到远端' action
    ui_action 2 '从远端下载' action
    ui_action 3 '新建 SSH 连接' action
    ui_menu_footer '返回'; ui_read_choice choice
    case "$choice" in
      0) return 0 ;;
      3) ssh_client_edit || true; pause; continue ;;
      1|2)
        id="$(read_input 'SSH 连接名称（0 返回）')"; [[ "$id" != 0 ]] || continue
        ui_hint '绝对路径可含英文字母、数字、空格及 _ . - /；不支持通配符或中文路径。'
        ui_hint '接收目录限 /root、/home、/srv、/mnt、/opt、/var/backups 下的子目录；本地接收目录须已存在。'
        local_path="$(read_input '本地路径')"; remote_path="$(read_input '远端路径')"
        policy="$(read_input '同名文件：skip 跳过 / update 更新覆盖' skip)"
        if [[ "$choice" == 1 ]]; then transfer_run "$id" push "$local_path" "$remote_path" "$policy" || true
        else transfer_run "$id" pull "$local_path" "$remote_path" "$policy" || true; fi
        pause ;;
      *) warn '未知选项' ;;
    esac
  done
}
