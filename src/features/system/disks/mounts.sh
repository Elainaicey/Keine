#!/usr/bin/env bash
# Transaction callbacks share scoped values with the actions.
# shellcheck disable=SC2034

storage_mount_line() {
  local pass=2
  [[ "$3" != xfs ]] || pass=0
  printf 'UUID=%s %s %s defaults,nofail,nodev,nosuid,x-systemd.device-timeout=10s 0 %s # keine-mount' "$1" "$2" "$3" "$pass"
}
storage_mount_verify() {
  local expected actual
  expected="$(blkid -c /dev/null -t "UUID=$STORAGE_UUID" -o device)" || return 1
  [[ -n "$expected" && "$expected" != *$'\n'* ]] || return 1
  actual="$(findmnt -rn -M "$STORAGE_TARGET" -o MAJ:MIN)" || return 1
  [[ "$actual" == "$(lsblk -dnro MAJ:MIN -- "$expected")" && "$(findmnt -rn -M "$STORAGE_TARGET" -o FSTYPE)" == "$STORAGE_FS" ]]
}
storage_mount_writable() {
  local options
  options="$(findmnt -rn -M "$STORAGE_TARGET" -o OPTIONS)" || return 1
  [[ ",$options," == *,rw,* ]]
}
storage_mount_reload() {
  if command_exists systemctl; then systemctl daemon-reload; fi
}
storage_mount_apply() {
  LC_ALL=C findmnt --verify --tab-file "$STORAGE_FSTAB" && storage_mount_reload || return 1
  if [[ "$STORAGE_MODE" == add ]]; then
    storage_probe "$STORAGE_DEVICE" && [[ "$(storage_identity)" == "$STORAGE_IDENTITY" ]] || return 1
    mount -T "$STORAGE_FSTAB" -- "$STORAGE_TARGET" || return 1
    storage_mount_verify && storage_mount_writable
  elif [[ "$STORAGE_WAS_MOUNTED" == 1 ]]; then
    storage_mount_verify && umount -- "$STORAGE_TARGET" || return 1
    ! findmnt -rn -M "$STORAGE_TARGET" >/dev/null
  fi
}
storage_mount_rollback() {
  storage_mount_reload || return 1
  if [[ "$STORAGE_MODE" == add ]]; then
    if findmnt -rn -M "$STORAGE_TARGET" >/dev/null; then storage_mount_verify && umount -- "$STORAGE_TARGET"; fi
  elif [[ "$STORAGE_WAS_MOUNTED" == 1 ]]; then
    if ! findmnt -rn -M "$STORAGE_TARGET" >/dev/null; then mount -T "$STORAGE_FSTAB" -- "$STORAGE_TARGET" || return 1; fi
    storage_mount_verify
  fi
}
storage_mount_add() (
  local device="$1" target="$2" payload existing fstab_stamp fstab_mode
  local STORAGE_TARGET="$2" STORAGE_DEVICE STORAGE_UUID STORAGE_FS STORAGE_IDENTITY STORAGE_MODE=add
  require_root
  storage_probe "$device" && storage_filesystem && storage_target_valid "$target" && storage_fstab_safe || return 1
  STORAGE_DEVICE="${DISK[device]}"; STORAGE_UUID="${DISK[UUID]}"; STORAGE_FS="${DISK[FSTYPE]}"; STORAGE_IDENTITY="$(storage_identity)"
  existing="$(storage_mounts "$STORAGE_DEVICE")" || return 1
  [[ -z "$existing" ]] || { warn '设备已经挂载，不重复挂载。'; return 1; }
  [[ ! -d "$target" || -z "$(find "$target" -mindepth 1 -maxdepth 1 -print -quit)" ]] || { warn '挂载点非空，拒绝遮盖已有数据。'; return 1; }
  if awk -v src="UUID=$STORAGE_UUID" -v target="$target" '$1==src || $2==target {found=1} END{exit !found}' "$STORAGE_FSTAB" ||
    findmnt --fstab --evaluate --tab-file "$STORAGE_FSTAB" -rn -S "$STORAGE_DEVICE" >/dev/null; then warn 'fstab 已引用设备或挂载点，不接管。'; return 1; fi
  fstab_stamp="$(changes_fingerprint "$STORAGE_FSTAB")"
  fstab_mode="$(stat -c %a -- "$STORAGE_FSTAB")" || return 1
  ui_kv '挂载' "$STORAGE_DEVICE → $target · $STORAGE_FS"
  ui_note '按 UUID 写入 fstab；启用开机挂载、nofail、nodev 和 nosuid。保留磁盘现有数据。'
  confirm '保存并挂载？' || return 0
  (( DRY_RUN == 0 )) || { info '将验证 fstab 并挂载目标设备。'; return 0; }
  storage_lock || return 1
  [[ "$fstab_stamp" == "$(changes_fingerprint "$STORAGE_FSTAB")" ]] || { warn "fstab 已变化，请刷新后重试。"; return 1; }
  storage_probe "$STORAGE_DEVICE" && [[ "$(storage_identity)" == "$STORAGE_IDENTITY" ]] && storage_target_valid "$target" || return 1
  existing="$(storage_mounts "$STORAGE_DEVICE")" || return 1
  [[ -z "$existing" ]] || return 1
  [[ ! -d "$target" || -z "$(find "$target" -mindepth 1 -maxdepth 1 -print -quit)" ]] || return 1
  (umask 077; mkdir -p -- "$target") || return 1
  payload="$(cat -- "$STORAGE_FSTAB")"$'\n'"$(storage_mount_line "$STORAGE_UUID" "$target" "$STORAGE_FS")"
  config_file_write "$STORAGE_FSTAB" "$fstab_mode" "$payload" storage_mount_apply storage_mount_rollback || return 1
  audit "action=disk-mount uuid=$STORAGE_UUID target=$target"
  ui_success '挂载与 UUID 已验证；空挂载目录会保留。'
)
storage_mount_remove() (
  local target="$1" line uuid fs rest entry payload fstab_stamp fstab_mode
  local STORAGE_TARGET="$1" STORAGE_UUID STORAGE_FS STORAGE_MODE=remove STORAGE_WAS_MOUNTED=0
  require_root
  storage_target_valid "$target" && storage_fstab_safe || return 1
  entry="$(changes_file_entry "$STORAGE_FSTAB")"
  case "$(changes_file_status "$entry")" in ready|unchanged) ;; *) warn 'fstab 归属记录缺失或存在外部修改。'; return 1 ;; esac
  line="$(awk -v t="$target" '$2==t && $7=="#" && $8=="keine-mount" {print}' "$STORAGE_FSTAB")"
  [[ -n "$line" && "$line" != *$'\n'* ]] || return 1
  IFS=' ' read -r uuid rest fs rest <<<"$line"
  STORAGE_UUID="${uuid#UUID=}"; STORAGE_FS="$fs"
  [[ "$line" == "$(storage_mount_line "$STORAGE_UUID" "$target" "$fs")" ]] || return 1
  if findmnt -rn -M "$target" >/dev/null; then STORAGE_WAS_MOUNTED=1; storage_mount_verify || { warn '挂载源已被外部改变。'; return 1; }; fi
  fstab_stamp="$(changes_fingerprint "$STORAGE_FSTAB")"
  fstab_mode="$(stat -c %a -- "$STORAGE_FSTAB")" || return 1
  ui_note '仅卸载并移除这条项目挂载记录；保留设备、文件系统和数据，不使用强制卸载。'
  confirm "移除挂载 $target？" || return 0
  (( DRY_RUN == 0 )) || { info '将卸载并删除项目 fstab 条目。'; return 0; }
  storage_lock || return 1
  [[ "$fstab_stamp" == "$(changes_fingerprint "$STORAGE_FSTAB")" ]] || return 1
  payload="$(awk -v t="$target" '!($2==t && $7=="#" && $8=="keine-mount")' "$STORAGE_FSTAB")"
  config_file_write "$STORAGE_FSTAB" "$fstab_mode" "$payload" storage_mount_apply storage_mount_rollback || return 1
  audit "action=disk-unmount uuid=$STORAGE_UUID target=$target"
  ui_success '挂载记录已移除，数据保留。'
)
storage_managed_mounts() { [[ -f "$STORAGE_FSTAB" ]] && awk '$7=="#" && $8=="keine-mount" {print $2}' "$STORAGE_FSTAB"; }
storage_fstab_restore_guard() {
  [[ -z "$(storage_managed_mounts)" ]] || { warn '请先在磁盘管理中逐项移除项目挂载，再撤销 fstab；不会自动卸载业务磁盘。'; return 1; }
}
