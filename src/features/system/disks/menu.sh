#!/usr/bin/env bash
# Transaction callbacks share scoped values with the actions.
# shellcheck disable=SC2034

storage_disks_menu() {
  local choice device target
  require_root
  while true; do
    ui_page '存储与磁盘 › 挂载与扩容'
    ui_section '块设备' primary
    lsblk -o NAME,TYPE,FSTYPE,SIZE,UUID,MOUNTPOINTS || true
    ui_section '挂载与扩容' primary
    ui_action 1 '挂载已有文件系统' action 'ext4 / XFS，随系统启动挂载'
    ui_action 2 '扩分区与文件系统' warning
    ui_action 3 '挂载与 fstab 检查' action
    ui_section '卸载与初始化' primary
    ui_action 4 '移除项目挂载' warning '保留数据'
    ui_action 5 '初始化空白设备为 ext4' danger
    ui_menu_footer '返回'; ui_read_choice choice
    case "$choice" in
      0) return 0 ;;
      1|2|5)
        device="$(read_input '设备路径（例如 /dev/vdb1；0 返回）')"; [[ "$device" != 0 ]] || continue
        case "$choice" in
          1) target="$(read_input '挂载点（/mnt/名称 或 /srv/名称）')"; storage_mount_add "$device" "$target" || true ;;
          2) storage_expand "$device" || true ;;
          5) storage_format "$device" || true ;;
        esac ;;
      4) storage_managed_mounts; target="$(read_input '项目挂载点（0 返回）')"; [[ "$target" != 0 ]] || continue; storage_mount_remove "$target" || true ;;
      3) system_storage_mounts_view || true ;;
      *) warn '请选择菜单中的编号。' ;;
    esac
    pause
  done
}
