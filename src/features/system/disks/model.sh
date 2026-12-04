#!/usr/bin/env bash

# Callbacks consume dynamically scoped transaction values.
# shellcheck disable=SC2034
STORAGE_FSTAB="${KEINE_STORAGE_FSTAB:-/etc/fstab}"
declare -Ag DISK
storage_block_device() { [[ -b "$1" ]]; }
storage_sysfs() { printf '/sys/class/block/%s' "${1##*/}"; }
storage_require() {
  local tool
  for tool in "$@"; do command_exists "$tool" || { warn "缺少 $tool，请先安装对应系统软件包。"; return 1; }; done
}
storage_lock() {
  local path
  require_root
  changes_storage_ready || return 1
  path="$(changes_root)/storage.lock"
  config_file_safe "$path" || return 1
  exec {STORAGE_LOCK_FD}>"$path" || return 1
  flock -n "$STORAGE_LOCK_FD" || { warn '另一项磁盘操作正在进行。'; return 1; }
}
storage_probe() {
  local device="$1" type parent field value holders
  storage_require lsblk blkid findmnt blockdev wipefs flock || return 1
  device="$(readlink -f -- "$device")" || return 1
  if ! { [[ "$device" =~ ^/dev/(sd[a-z]+[0-9]*|vd[a-z]+[0-9]*|xvd[a-z]+[0-9]*|nvme[0-9]+n[0-9]+(p[0-9]+)?)$ ]] && storage_block_device "$device"; }; then warn '仅支持普通磁盘/分区；LVM、RAID、加密卷和 loop 保留原生管理。'; return 1; fi
  type="$(lsblk -dnro TYPE -- "$device")" || return 1
  [[ "$type" == disk || "$type" == part ]] || return 1
  [[ "$(lsblk -dnro RO -- "$device")" == 0 ]] || { warn '设备只读或无法确认可写状态。'; return 1; }
  holders="$(find "$(storage_sysfs "$device")/holders" -mindepth 1 -maxdepth 1 -print)" || return 1
  [[ -z "$holders" ]] || { warn '设备正被其他块设备使用。'; return 1; }
  [[ "$(lsblk -nr -o NAME -- "$device" | wc -l)" == 1 ]] || { warn '设备包含分区或其他子设备，请选择具体分区。'; return 1; }
  DISK=([device]="$device" [type]="$type")
  for field in FSTYPE UUID MAJ:MIN; do
    value="$(lsblk -dnro "$field" -- "$device")" || return 1
    [[ "$value" != *$'\n'* && "$value" != *[[:cntrl:]]* ]] || return 1
    DISK[$field]="$value"
  done
  DISK[size]="$(blockdev --getsize64 "$device")" || return 1
  [[ "${DISK[size]}" =~ ^[1-9][0-9]*$ && "${DISK[MAJ:MIN]}" =~ ^[0-9]+:[0-9]+$ ]] || return 1
  if [[ "$type" == part ]]; then
    parent="$(lsblk -dnro PKNAME -- "$device")" || return 1
    [[ "$parent" =~ ^(sd[a-z]+|vd[a-z]+|xvd[a-z]+|nvme[0-9]+n[0-9]+)$ ]] || return 1
    [[ "$(lsblk -dnro TYPE -- "/dev/$parent")" == disk ]] || return 1
    DISK[parent]="/dev/$parent"
    DISK[partition]="$(cat "$(storage_sysfs "$device")/partition")" || return 1
    [[ "${DISK[partition]}" =~ ^[1-9][0-9]*$ ]] || return 1
  fi
}
storage_identity() {
  printf '%s|%s|%s|%s|%s' "${DISK[device]}" "${DISK[MAJ:MIN]}" "${DISK[UUID]}" "${DISK[FSTYPE]}" "${DISK[size]}"
}
storage_filesystem() {
  local uuid="${DISK[UUID]}" devices actual
  [[ "${DISK[FSTYPE]}" == ext4 || "${DISK[FSTYPE]}" == xfs ]] || { warn '仅支持 ext4 与 XFS。'; return 1; }
  [[ "$uuid" =~ ^[a-fA-F0-9-]{16,64}$ ]] || return 1
  devices="$(blkid -c /dev/null -t "UUID=$uuid" -o device)" || return 1
  if ! { [[ "$devices" != *$'\n'* && "$(readlink -f -- "$devices")" == "${DISK[device]}" ]]; }; then warn 'UUID 不唯一或无法定位设备。'; return 1; fi
  actual="$(blkid -p -s TYPE -o value "${DISK[device]}")" || return 1
  [[ "$actual" == "${DISK[FSTYPE]}" ]]
}
storage_mounts() {
  local result status=0
  result="$(findmnt -rn -S "$1" -o TARGET)" || status=$?
  [[ "$status" == 0 || "$status" == 1 ]] || return 1
  printf '%s' "$result"
}
storage_target_valid() {
  local path="$1" parent mode
  [[ "$path" =~ ^/(mnt|srv)/[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$ && "$(readlink -m -- "$path")" == "$path" && ! -L "$path" ]] || return 1
  parent="${path%/*}"
  for parent in "$parent" "$path"; do
    [[ -e "$parent" ]] || continue
    [[ -d "$parent" && "$(stat -c %u "$parent")" == 0 ]] || return 1
    mode="$(stat -c %a "$parent")" || return 1
    (( (8#$mode & 0022) == 0 )) || return 1
  done
}
storage_fstab_safe() {
  local mode
  config_file_safe "$STORAGE_FSTAB" && [[ -f "$STORAGE_FSTAB" && "$(stat -c %h "$STORAGE_FSTAB")" == 1 && "$(stat -c %u "$STORAGE_FSTAB")" == 0 ]] || return 1
  mode="$(stat -c %a "$STORAGE_FSTAB")" || return 1
  (( (8#$mode & 0022) == 0 ))
}
