#!/usr/bin/env bash
# Transaction callbacks share scoped values with the actions.
# shellcheck disable=SC2034

storage_blank_guard() {
  local device="$1" signatures mounts status=0
  storage_probe "$device" || return 1
  storage_require fuser mkfs.ext4 || return 1
  signatures="$(wipefs --no-act --noheadings --output TYPE "${DISK[device]}")" || return 1
  mounts="$(storage_mounts "${DISK[device]}")" || return 1
  if ! { [[ -z "$signatures" && -z "${DISK[FSTYPE]}" && -z "$mounts" ]]; }; then warn '设备含签名、分区或挂载，拒绝格式化。'; return 1; fi
  fuser "${DISK[device]}" >/dev/null 2>&1 || status=$?
  [[ "$status" == 1 ]] || { warn '设备被进程打开或无法确认占用。'; return 1; }
}
storage_format() (
  local device="$1" identity typed
  require_root
  storage_blank_guard "$device" || return 1
  device="${DISK[device]}"; identity="$(storage_identity)"
  ui_kv '空白设备' "$device · ${DISK[size]} 字节"
  ui_danger '将创建 ext4 文件系统，不提供撤销；没有已知签名不代表设备从未存过数据。'
  typed="$(read_input "输入完整设备路径 $device 以确认")"
  [[ "$typed" == "$device" ]] || return 0
  (( DRY_RUN == 0 )) || { info "将对 $device 创建 ext4。"; return 0; }
  storage_lock && storage_blank_guard "$device" && [[ "$identity" == "$(storage_identity)" ]] || return 1
  mkfs.ext4 "$device" || { warn '格式化未完成，不尝试恢复旧数据。'; return 1; }
  storage_probe "$device" && storage_filesystem && [[ "${DISK[FSTYPE]}" == ext4 ]] || return 1
  audit "action=disk-format device=$device uuid=${DISK[UUID]}"
  ui_success 'ext4 已创建，可从挂载入口选择此设备。'
)
storage_expand() (
  local device="$1" target options identity parent='' partition='' plan='' plan_status=0 changed=0 before_fs after_fs before_device
  local directory baseline temporary=''
  require_root
  storage_probe "$device" && storage_filesystem || return 1
  device="${DISK[device]}"; identity="$(storage_identity)"; before_device="${DISK[size]}"
  target="$(storage_mounts "$device")" || return 1
  if ! { [[ -n "$target" && "$target" != *$'\n'* && "$target" != *'\x'* ]]; }; then warn '扩容要求一个已挂载的 ext4/XFS 文件系统。'; return 1; fi
  options="$(findmnt -rn -M "$target" -o OPTIONS)" || return 1
  [[ ",$options," == *,rw,* ]] || { warn '只读挂载不能在线扩容。'; return 1; }
  if [[ "${DISK[FSTYPE]}" == ext4 ]]; then storage_require resize2fs || return 1
  else storage_require xfs_growfs || return 1; fi
  if [[ "${DISK[type]}" == part ]]; then
    storage_require growpart sfdisk || return 1
    parent="${DISK[parent]}"; partition="${DISK[partition]}"
    plan="$(LC_ALL=C growpart -N "$parent" "$partition" 2>&1)" || plan_status=$?
    if [[ "$plan_status" == 0 ]]; then changed=1
    elif [[ "$plan_status" != 1 || "$plan" != NOCHANGE:* ]]; then warn '无法安全生成分区扩容计划。'; printf '%s\n' "$plan"; return 1; fi
  fi
  ui_kv '扩容对象' "$device · ${DISK[FSTYPE]} · $target"
  [[ -z "$plan" ]] || printf '%s\n' "$plan"
  ui_note '先在云平台增大磁盘。将扩展至可用空间，不缩容；分区与文件系统扩容不自动回滚。'
  confirm '已备份重要数据，并执行扩容？' || return 0
  (( DRY_RUN == 0 )) || { info '将按计划扩分区（如需要），再扩文件系统。'; return 0; }
  storage_lock || return 1
  storage_probe "$device" && storage_filesystem && [[ "$identity" == "$(storage_identity)" && "$(storage_mounts "$device")" == "$target" ]] || return 1
  options="$(findmnt -rn -M "$target" -o OPTIONS)" || return 1
  [[ ",$options," == *,rw,* ]] || return 1
  before_fs="$(df -B1 --output=size -- "$target" | awk 'NR==2{print $1}')"
  [[ "$before_fs" =~ ^[1-9][0-9]*$ ]] || return 1
  if [[ "$changed" == 1 ]]; then
    directory="$STATE_ROOT/storage-expansion"
    [[ "$(readlink -m -- "$directory")" == "$directory" ]] || return 1
    (umask 077; mkdir -p -- "$directory") || return 1
    baseline="$directory/${DISK[UUID]}.before"
    config_file_safe "$baseline" || return 1
    if [[ ! -e "$baseline" ]]; then
      temporary="$(mktemp "$directory/.partition.XXXXXX")" || return 1
      trap '[[ -z "$temporary" ]] || rm -f -- "$temporary"' EXIT
      sfdisk --dump "$parent" >"$temporary" && chmod 600 "$temporary" && mv -T -- "$temporary" "$baseline" || return 1
    fi
    LC_ALL=C growpart --update on "$parent" "$partition" || { warn '分区扩容未完成，可能已有部分变化；请检查磁盘，不自动回缩。'; return 1; }
    [[ "$(blockdev --getsize64 "$device")" -gt "$before_device" ]] || { warn '内核尚未识别更大分区，停止扩文件系统；请检查是否需要重启。'; return 1; }
  fi
  if [[ "${DISK[FSTYPE]}" == ext4 ]]; then resize2fs "$device" || { warn '文件系统扩容失败，已扩大的分区保留；修复后可重试。'; return 1; }
  else xfs_growfs -d "$target" || { warn 'XFS 扩容失败，已扩大的分区保留；修复后可重试。'; return 1; }; fi
  after_fs="$(df -B1 --output=size -- "$target" | awk 'NR==2{print $1}')"
  [[ "$after_fs" =~ ^[1-9][0-9]*$ && "$after_fs" -ge "$before_fs" ]] || return 1
  audit "action=disk-expand device=$device before=$before_fs after=$after_fs"
  ui_kv '文件系统容量' "$before_fs → $after_fs 字节"
  if (( after_fs > before_fs )); then ui_success '文件系统容量增长已验证。'
  else ui_note '文件系统容量未增加，可能已达到设备可用上限。'; fi
)
