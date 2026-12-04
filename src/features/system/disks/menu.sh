#!/usr/bin/env bash
# Transaction callbacks share scoped values with the actions.
# shellcheck disable=SC2034

storage_disks_menu() {
  local choice device target
  require_root
  while true; do
    ui_page '磁盘挂载与扩容'
    lsblk -o NAME,TYPE,FSTYPE,SIZE,UUID,MOUNTPOINTS || true
    ui_action 1 '挂载已有 ext4 / XFS（开机挂载）' action
    ui_action 2 '移除项目挂载（保留数据）' warning
    ui_action 3 '扩分区与文件系统' warning
    ui_action 4 '空白设备初始化为 ext4' danger
    ui_action 5 '挂载与 fstab 检查' action
    ui_menu_footer '返回'; ui_read_choice choice
    case "$choice" in
      0) return 0 ;;
      1|3|4)
        device="$(read_input '设备路径（例如 /dev/vdb1；0 返回）')"; [[ "$device" != 0 ]] || continue
        case "$choice" in
          1) target="$(read_input '挂载点（/mnt/名称 或 /srv/名称）')"; storage_mount_add "$device" "$target" || true ;;
          3) storage_expand "$device" || true ;;
          4) storage_format "$device" || true ;;
        esac ;;
      2) storage_managed_mounts; target="$(read_input '项目挂载点（0 返回）')"; [[ "$target" != 0 ]] || continue; storage_mount_remove "$target" || true ;;
      5) system_storage_mounts_view || true ;;
      *) continue ;;
    esac
    pause
  done
}
