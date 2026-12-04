#!/usr/bin/env bash
# Offline rsync argument capture; no network or real credentials.
# shellcheck disable=SC2034,SC2317,SC2329
set -Eeuo pipefail
IFS=$'\n\t'
umask 077
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
transfer_test_root="$(mktemp -d)"
trap 'rm -rf -- "$transfer_test_root"' EXIT
. "$ROOT_DIR/src/core/runtime.sh"
. "$ROOT_DIR/src/core/validation.sh"
. "$ROOT_DIR/src/core/ui.sh"
. "$ROOT_DIR/src/core/changes.sh"
. "$ROOT_DIR/src/features/security/transfer.sh"
declare -A SSH_CLIENT=([host]='2001:db8::1' [user]=worker)
declare -a SSH_CLIENT_OPTIONS=(-F /dev/null -o StrictHostKeyChecking=ask -o ForwardAgent=no)
require_root() { :; }
audit() { :; }
ssh_client_root() { printf '%s/client' "$transfer_test_root"; }
ssh_client_load() { [[ "$1" == work ]]; }
ssh_client_options() { :; }
mkdir -p "$transfer_test_root/client/profiles" "$transfer_test_root/source directory" "$transfer_test_root/download"
printf profile >"$transfer_test_root/client/profiles/work.conf"
confirm() { [[ "${test_cancel:-0}" == 0 ]]; }
# Keep strict path validator for explicit path tests; action fixture paths live in /tmp.
eval "$(declare -f transfer_path_valid | sed '1s/transfer_path_valid/transfer_original_path_valid/')"
transfer_path_valid() { [[ "$1" == "$transfer_test_root/"* ]] || transfer_original_path_valid "$@"; }
rsync() {
  printf '%s\n' "$@" >>"$transfer_test_root/arguments"
  local previous='' arg preview=0
  for arg in "$@"; do
    if [[ "$previous" == -e ]]; then
      [[ -x "$arg" ]] || die 'SSH wrapper missing'
      grep -Fq 'StrictHostKeyChecking=ask' "$arg" || die '传输关闭了主机检查'
      printf '%s' "${arg%/ssh}" >"$transfer_test_root/wrapper"
    fi
    [[ "$arg" != --dry-run ]] || preview=1
    previous="$arg"
  done
  if (( preview == 1 )); then [[ "${test_preview_fail:-0}" == 0 ]]
  else printf 'actual\n' >>"$transfer_test_root/executed"; return "${test_transfer_status:-0}"; fi
}
# shellcheck disable=SC2016
for path in '/etc' '/etc/passwd' '/root/../etc' '/srv/data;id' '/srv/*' '/srv/$(id)'; do
  if transfer_original_path_valid "$path" destination; then die "接受非法接收路径 $path"; fi
done
transfer_original_path_valid '/srv/my data/' destination || die '拒绝普通空格路径'
DRY_RUN=1
transfer_run work push "$transfer_test_root/source directory/" /srv/received skip >/dev/null
[[ ! -e "$transfer_test_root/arguments" ]] || die '预览发起传输'
DRY_RUN=0
transfer_run work push "$transfer_test_root/source directory/" '/srv/remote data' skip >/dev/null
for arg in --ignore-existing --protect-args --no-links 'worker@[2001:db8::1]:/srv/remote data/'; do
  grep -Fxq -- "$arg" "$transfer_test_root/arguments" || die "参数丢失：$arg"
done
if grep -Fxq -- '--delete' "$transfer_test_root/arguments"; then die '不应删除远端文件'; fi
[[ ! -e "$(cat "$transfer_test_root/wrapper")" ]] || die 'SSH wrapper 未清理'
rm "$transfer_test_root/arguments" "$transfer_test_root/executed"
test_preview_fail=1
if transfer_run work pull "$transfer_test_root/download" /srv/source update >/dev/null 2>&1; then die '预览失败仍继续'; fi
[[ ! -e "$transfer_test_root/executed" ]] || die '预览失败后发生实际传输'
unset test_preview_fail
test_cancel=1
transfer_run work pull "$transfer_test_root/download" /srv/source skip >/dev/null
[[ ! -e "$transfer_test_root/executed" ]] || die '取消确认仍传输'
unset test_cancel
test_transfer_status=23
if transfer_run work pull "$transfer_test_root/download" /srv/source update >/dev/null 2>&1; then die '部分失败报告成功'; fi
[[ ! -e "$(cat "$transfer_test_root/wrapper")" ]] || die '失败后未清理暂存文件'
printf 'PASS: SSH transfer preview, quoting, overwrite policy and failure handling\n'
