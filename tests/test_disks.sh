#!/usr/bin/env bash
# Fully isolated block-device, mount and growth simulation. No real disk operations.
# shellcheck disable=SC2034,SC2317,SC2329
set -Eeuo pipefail
IFS=$'\n\t'
umask 077
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
disk_test_root="$(mktemp -d)"
trap 'rm -rf -- "$disk_test_root"' EXIT
KEINE_STATE_ROOT="$disk_test_root/keine-state"
KEINE_STORAGE_FSTAB="$disk_test_root/fstab"
. "$ROOT_DIR/src/core/runtime.sh"
. "$ROOT_DIR/src/core/validation.sh"
. "$ROOT_DIR/src/core/ui.sh"
. "$ROOT_DIR/src/core/changes.sh"
. "$ROOT_DIR/src/core/configuration.sh"
. "$ROOT_DIR/src/features/system/disks.sh"
. "$ROOT_DIR/src/features/recovery.sh"
CHANGES_ENABLED=1
require_root() { :; }
confirm() { :; }
audit() { :; }
flock() { :; }
systemctl() { :; }
storage_block_device() { [[ "$1" == /dev/vdb1 || "$1" == /dev/vdb ]]; }
storage_sysfs() { printf '%s/sys' "$disk_test_root"; }
readlink() { if [[ "${*: -1}" == /dev/vdb* ]]; then printf '%s\n' "${*: -1}"; else command readlink "$@"; fi; }
stat() {
  case "$2" in %u) printf 0 ;; %a) printf 600 ;; *) command stat "$@" ;; esac
}
mkdir -p "$disk_test_root/sys/holders" "$disk_test_root/mnt"
printf 1 >"$disk_test_root/sys/partition"
printf 'ext4' >"$disk_test_root/fs"
printf '1000000' >"$disk_test_root/device-size"
printf '800000' >"$disk_test_root/fs-size"
printf '# existing fstab\n' >"$STORAGE_FSTAB"
: >"$disk_test_root/mounted"
disk_uuid=12345678-abcd-abcd-abcd-123456789abc
disk_target="$disk_test_root/mnt/data"
eval "$(declare -f storage_target_valid | sed '1s/storage_target_valid/storage_original_target_valid/')"
storage_target_valid() { [[ "$1" == "$disk_target" && ! -L "$1" && "$(readlink -m -- "$1")" == "$1" ]]; }
lsblk() {
  if [[ "$1" == -nr ]]; then printf 'vdb1\n'; [[ "${test_children:-0}" == 0 ]] || printf 'child\n'; return 0; fi
  case "$2" in
    TYPE) if [[ "${*: -1}" == /dev/vdb1 ]]; then printf part; else printf disk; fi ;;
    RO) printf '%s' "${test_device_ro:-0}" ;;
    FSTYPE) cat "$disk_test_root/fs" ;;
    UUID) [[ ! -s "$disk_test_root/fs" ]] || printf '%s' "$disk_uuid" ;;
    MAJ:MIN) printf '8:17' ;;
    PKNAME) printf vdb ;;
    *) return 2 ;;
  esac
}
blockdev() { cat "$disk_test_root/device-size"; }
blkid() {
  case "$1" in
    -c) printf '/dev/vdb1\n'; [[ "${test_duplicate:-0}" == 0 ]] || printf '/dev/vdc1\n' ;;
    -p) cat "$disk_test_root/fs" ;;
    -U) printf /dev/vdb1 ;;
    *) return 2 ;;
  esac
  return 0
}
wipefs() { [[ ! -s "$disk_test_root/fs" ]] || printf '%s\n' "$(cat "$disk_test_root/fs")"; return 0; }
findmnt() {
  case "$1" in
    --verify) [[ "${test_invalid_fstab:-0}" == 0 ]]; return ;;
    --fstab) [[ "${test_fstab_alias:-0}" == 1 ]]; return ;;
  esac
  [[ -s "$disk_test_root/mounted" ]] || return 1
  case "${*: -1}" in
    TARGET) cat "$disk_test_root/mounted" ;;
    MAJ:MIN) printf '8:17' ;;
    FSTYPE) cat "$disk_test_root/fs" ;;
    OPTIONS) printf '%s' "${test_mount_options:-rw,relatime}" ;;
    *) cat "$disk_test_root/mounted" ;;
  esac
}
mount() { [[ "${test_mount_fail:-0}" == 0 ]] || return 1; printf '%s' "${*: -1}" >"$disk_test_root/mounted"; }
umount() { [[ "${test_busy:-0}" == 0 ]] || return 1; : >"$disk_test_root/mounted"; }
fuser() { return 1; }
mkfs.ext4() { [[ "$#" == 1 && "$1" == /dev/vdb1 ]] || die '格式化携带强制选项或错误设备'; printf ext4 >"$disk_test_root/fs"; printf format >>"$disk_test_root/actions"; }
read_input() { printf /dev/vdb1; }
growpart() {
  if [[ "$1" == -N ]]; then
    if [[ "${test_nochange:-0}" == 1 ]]; then printf 'NOCHANGE: partition already grown'; return 1; fi
    printf 'CHANGE: partition can grow'; return 0
  fi
  [[ "$1" == --update && "$2" == on && "$3" == /dev/vdb && "$4" == 1 ]] || die '扩分区未要求内核更新'
  printf 'grow\n' >>"$disk_test_root/actions"
  printf 2000000 >"$disk_test_root/device-size"
  [[ "${test_grow_fail:-0}" == 0 ]]
}
sfdisk() { [[ "$1" == --dump ]] || die '不应写分区表'; printf 'label: gpt\n/dev/vdb1 : start=2048, size=1953\n'; }
resize2fs() {
  printf 'resize\n' >>"$disk_test_root/actions"
  [[ "${test_resize_fail:-0}" == 0 ]] || return 1
  printf 1800000 >"$disk_test_root/fs-size"
}
xfs_growfs() { [[ "$1" == -d && "$2" == "$disk_target" ]] || die 'XFS 目标错误'; resize2fs; }
df() { printf '1B-blocks\n%s\n' "$(cat "$disk_test_root/fs-size")"; }
if storage_probe /dev/mapper/vg-data >/dev/null 2>&1; then die '接受复杂设备'; fi
for path in / /etc /mnt/../etc '/mnt/name space'; do
  if storage_original_target_valid "$path"; then die '接受危险挂载点'; fi
done
test_device_ro=1
if storage_probe /dev/vdb1 >/dev/null 2>&1; then die '接受只读设备'; fi
unset test_device_ro
storage_probe /dev/vdb1
test_duplicate=1
if storage_filesystem >/dev/null 2>&1; then die '接受重复 UUID'; fi
unset test_duplicate
DRY_RUN=1
storage_mount_add /dev/vdb1 "$disk_target" >/dev/null
[[ ! -e "$STATE_ROOT" && ! -e "$disk_target" && ! -s "$disk_test_root/mounted" ]] || die '预览写入挂载状态'
DRY_RUN=0
test_mount_fail=1
if storage_mount_add /dev/vdb1 "$disk_target" >/dev/null 2>&1; then die '挂载失败仍成功'; fi
[[ "$(cat "$STORAGE_FSTAB")" == '# existing fstab' ]] || die '挂载失败未回退 fstab'
unset test_mount_fail
test_mount_options=ro,relatime
if storage_mount_add /dev/vdb1 "$disk_target" >/dev/null 2>&1; then die '只读挂载当作可写成功'; fi
[[ ! -s "$disk_test_root/mounted" ]] || die '只读失败后未撤销本次挂载'
unset test_mount_options
storage_mount_add /dev/vdb1 "$disk_target" >/dev/null
[[ "$(command stat -c %a "$STORAGE_FSTAB")" == 600 ]] || die '挂载扩大了原 fstab 权限'
grep -Fq "UUID=$disk_uuid $disk_target ext4" "$STORAGE_FSTAB" || die '未写 UUID 挂载'
if storage_fstab_restore_guard >/dev/null 2>&1; then die '恢复中心允许自动卸载业务盘'; fi
if recovery_restore_file "$(changes_file_entry "$STORAGE_FSTAB")" >/dev/null 2>&1; then die '恢复入口绕过业务磁盘保护'; fi
printf 'keep' >"$disk_target/important-data"
test_busy=1
if storage_mount_remove "$disk_target" >/dev/null 2>&1; then die '忙挂载仍报告删除成功'; fi
grep -Fq '# keine-mount' "$STORAGE_FSTAB" || die '卸载失败丢失 fstab 条目'
unset test_busy
printf '# external\n' >>"$STORAGE_FSTAB"
if storage_mount_remove "$disk_target" >/dev/null 2>&1; then die '覆盖外部 fstab 修改'; fi
sed -i '/^# external$/d' "$STORAGE_FSTAB"
storage_mount_remove "$disk_target" >/dev/null
[[ ! -s "$disk_test_root/mounted" && -f "$disk_target/important-data" ]] || die '未卸载或删除了数据'
storage_fstab_restore_guard
# Formatting only blank devices, never force existing signatures away.
if storage_format /dev/vdb1 >/dev/null 2>&1; then die '格式化已有文件系统'; fi
: >"$disk_test_root/fs"
DRY_RUN=1
storage_format /dev/vdb1 >/dev/null
[[ ! -e "$disk_test_root/actions" ]] || die '格式化预览执行写入'
DRY_RUN=0
storage_format /dev/vdb1 >/dev/null
[[ "$(cat "$disk_test_root/fs")" == ext4 ]] || die '未验证格式化结果'
rm "$disk_test_root/actions"
printf '%s' "$disk_target" >"$disk_test_root/mounted"
DRY_RUN=1
storage_expand /dev/vdb1 >/dev/null
[[ ! -e "$disk_test_root/actions" && ! -e "$STATE_ROOT/storage-expansion" ]] || die '扩容预览修改磁盘'
DRY_RUN=0
test_grow_fail=1
if storage_expand /dev/vdb1 >/dev/null 2>&1; then die '忽略扩分区失败'; fi
[[ "$(cat "$disk_test_root/actions")" == grow ]] || die '扩分区失败后继续改文件系统'
[[ "$(cat "$disk_test_root/device-size")" == 2000000 ]] || die '失败后自动缩回分区'
baseline="$STATE_ROOT/storage-expansion/$disk_uuid.before"
[[ -s "$baseline" ]] || die '缺少首次分区表记录'
baseline_content="$(cat "$baseline")"
unset test_grow_fail
rm "$disk_test_root/actions"
test_nochange=1; test_resize_fail=1
if storage_expand /dev/vdb1 >/dev/null 2>&1; then die '忽略文件系统扩容失败'; fi
[[ "$(cat "$disk_test_root/actions")" == resize ]] || die 'NOCHANGE 时仍扩分区'
unset test_resize_fail
storage_expand /dev/vdb1 >/dev/null
[[ "$(cat "$disk_test_root/fs-size")" == 1800000 && "$(cat "$baseline")" == "$baseline_content" ]] || die '容量验证或首次记录错误'
printf xfs >"$disk_test_root/fs"
storage_expand /dev/vdb1 >/dev/null
unset test_nochange
printf ext4 >"$disk_test_root/fs"
printf 1000000 >"$disk_test_root/device-size"
printf 800000 >"$disk_test_root/fs-size"
rm "$disk_test_root/actions"
storage_expand /dev/vdb1 >/dev/null
[[ "$(cat "$disk_test_root/actions")" == $'grow\nresize' ]] || die '扩容操作顺序错误'
printf 'PASS: disk ownership, mount rollback, blank initialization and growth failures\n'
