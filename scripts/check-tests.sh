#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1 && pwd)"
cd "$ROOT_DIR"

test_files=()
if [[ "${1:-}" == --changed ]]; then
  [[ $# == 2 ]] || { printf '用法：check-tests.sh --changed COMMIT\n' >&2; exit 1; }
  base="$(git rev-parse --verify "$2^{commit}")" || exit 1
  selected=()
  all_needed=0
  while IFS= read -r path; do
    case "$path" in
      tests/test_*.sh)
        name="${path#tests/test_}"; name="${name%.sh}"
        [[ ! -f "$path" ]] || selected+=("$name") ;;
      src/integrations/network-tuning.sh|src/integrations/network-tuning/*)
        selected+=(tuning_strategies tuning_runtime tuning_comparison native_recovery cli on_demand) ;;
      src/core/firewall.sh|src/features/security/firewall.sh|src/features/security/firewall/*)
        selected+=(firewall_detection native_firewall security security_policy cli) ;;
      src/features/security/users.sh|src/features/security/users/*)
        selected+=(users cli native_recovery uninstall on_demand) ;;
      src/features/security/transfer.sh)
        selected+=(transfer ssh_client cli on_demand) ;;
      src/features/system/disks.sh|src/features/system/disks/*|src/features/system/storage.sh)
        selected+=(disks storage native_recovery cli on_demand) ;;
      src/features/system.sh|src/features/system/menu.sh)
        selected+=(disks storage users cli on_demand) ;;
      src/features/recovery.sh)
        selected+=(users disks native_recovery tuning_strategies tuning_runtime node_network web forwarding frp ssh_keys) ;;
      src/features/security/ssh*.sh|src/features/security/activity.sh|src/features/security/menu.sh|src/features/security.sh)
        selected+=(security security_policy ssh_keys ssh_accounts ssh_key_options ssh_client transfer users cli native_recovery uninstall on_demand) ;;
      src/features/network/frp.sh|src/features/network/frp/*)
        selected+=(frp cli on_demand) ;;
      src/features/software/releases.sh|config/official-releases.tsv)
        selected+=(releases frp catalog cli) ;;
      src/features/software/catalog/views.sh|config/software.tsv|config/software-effects.tsv)
        selected+=(catalog catalog_ui frp cli) ;;
      src/features/network/menu.sh)
        selected+=(transfer ssh_client cli on_demand) ;;
      src/features/network/forwarding.sh|src/features/network/forwarding/*|src/features/network.sh)
        selected+=(forwarding frp node_network cli) ;;
      scripts/install.sh|install.sh)
        selected+=(toolkit_update uninstall cli) ;;
      src/features/apps/web.sh|src/features/apps/web/*|src/features/security/certificates.sh|src/features/security/certificates/*)
        selected+=(web certificates cli on_demand) ;;
      src/features/apps.sh|src/features/apps/menu.sh|src/features/apps/services/detail.sh|src/features/apps/services/actions.sh)
        selected+=(apps app_health web frp cli) ;;
      bin/keine)
        selected+=(cli on_demand) ;;
      src/core/ui.sh)
        selected+=(ui catalog_ui cli) ;;
      config/software-guides.tsv|config/navigation.tsv)
        selected+=(catalog_ui apps cli) ;;
      src/features/maintenance.sh|src/features/maintenance/menu.sh)
        selected+=(toolkit_update toolkit_doctor uninstall cli on_demand) ;;
      scripts/check-tests.sh|.github/workflows/ci.yml)
        selected+=(cli on_demand) ;;
      src/*|bin/*|scripts/*|config/*) all_needed=1 ;;
    esac
  done < <(git diff --name-only "$base" HEAD)
  if (( all_needed == 0 )); then
    if (( ${#selected[@]} == 0 )); then printf 'PASS: 此变更无需功能回归\n'; exit 0; fi
    mapfile -t selected < <(printf '%s\n' "${selected[@]}" | LC_ALL=C sort -u)
    set -- "${selected[@]}"
  else
    # Unmapped runtime changes are conservatively treated as cross-cutting.
    set --
  fi
fi
if (( $# > 0 )); then
  for name in "$@"; do
    if [[ ! "$name" =~ ^[a-z0-9_]+$ || ! -f "tests/test_$name.sh" ]]; then
      printf 'FAIL: 未知测试：%s\n' "$name" >&2
      exit 1
    fi
    test_files+=("tests/test_$name.sh")
  done
else
  shopt -s nullglob
  test_files=(tests/test_*.sh)
fi
(( ${#test_files[@]} > 0 )) || {
  printf 'FAIL: 没有可运行的测试\n' >&2
  exit 1
}

printf '[tests] 离线回归（%s 个脚本）\n' "${#test_files[@]}"
for test_file in "${test_files[@]}"; do
  bash "$test_file"
done
printf 'PASS: tests (%s)\n' "${#test_files[@]}"
