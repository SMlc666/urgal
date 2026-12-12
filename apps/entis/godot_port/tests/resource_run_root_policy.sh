# Shared run-root policy for resource-dependent smoke runners.
# Source this file from Bash; it intentionally performs no work at source time.

y2k_path_is_within() {
  local path="${1%/}/"
  local parent="${2%/}/"
  [[ "$path" == "$parent"* ]]
}

y2k_is_disk_backed_filesystem() {
  case "${1,,}" in
    ext2/ext3|ext4|xfs|btrfs|f2fs|zfs|bcachefs) return 0 ;;
    *) return 1 ;;
  esac
}

y2k_create_resource_run_root() {
  local prefix="${1:-}"
  shift || true
  local home_root="" candidate="" candidate_real="" filesystem_type="" run_root=""
  local user_home="" protected_root="" protected_real="" temp_root="" temp_real=""

  if [[ ! "$prefix" =~ ^[[:alnum:]_.-]+$ ]]; then
    echo "FAIL Invalid resource smoke run-root prefix: $prefix" >&2
    return 2
  fi
  if [[ ${Y2K_RUN_PARENT+x} ]]; then
    candidate="$Y2K_RUN_PARENT"
  else
    if ! home_root="$(realpath -e -- /home 2>/dev/null)" || [[ ! -d "$home_root" ]]; then
      echo "FAIL Resource smoke run roots default to disk-backed /home; set an explicit Y2K_RUN_PARENT if unavailable." >&2
      return 2
    fi
    # Prefer the user's writable home when it is under /home; root and other
    # users with homes elsewhere fall back to /home itself (never TMPDIR).
    if [[ -n "${HOME:-}" && -d "$HOME" ]] \
        && user_home="$(realpath -e -- "$HOME" 2>/dev/null)" \
        && y2k_path_is_within "$user_home" "$home_root" \
        && [[ -w "$user_home" && -x "$user_home" ]]; then
      candidate="$user_home"
    else
      candidate="$home_root"
    fi
  fi

  if [[ -z "$candidate" || ! -d "$candidate" || ! -w "$candidate" || ! -x "$candidate" ]]; then
    echo "FAIL Y2K_RUN_PARENT must be an existing writable/searchable directory on an allowlisted disk-backed filesystem: ${candidate:-<empty>}" >&2
    return 2
  fi
  if ! candidate_real="$(realpath -e -- "$candidate" 2>/dev/null)"; then
    echo "FAIL Could not canonicalize resource smoke run parent: $candidate" >&2
    return 2
  fi
  # Explicit storage can live outside /home, but never beneath a shared
  # temporary directory, even if its backing filesystem happens to be a disk.
  # Check canonical destinations so a symlink cannot bypass this policy.
  for temp_root in /tmp /var/tmp; do
    [[ -d "$temp_root" ]] || continue
    if ! temp_real="$(realpath -e -- "$temp_root" 2>/dev/null)"; then
      echo "FAIL Resource smoke run parent cannot be checked against $temp_root" >&2
      return 2
    fi
    if y2k_path_is_within "$candidate_real" "$temp_real"; then
      echo "FAIL Resource smoke run parent may not use temporary storage under $temp_root: $candidate_real" >&2
      return 2
    fi
  done

  for protected_root in "$@"; do
    [[ -n "$protected_root" ]] || continue
    if ! protected_real="$(realpath -e -- "$protected_root" 2>/dev/null)"; then
      echo "FAIL Could not canonicalize protected resource path: $protected_root" >&2
      return 2
    fi
    if y2k_path_is_within "$candidate_real" "$protected_real"; then
      echo "FAIL Resource smoke run parent overlaps a protected repository/project/game tree: $candidate_real" >&2
      return 2
    fi
  done

  if ! filesystem_type="$(stat -f -c '%T' -- "$candidate_real" 2>/dev/null)" || [[ -z "$filesystem_type" ]]; then
    echo "FAIL Could not identify the resource smoke run-parent filesystem: $candidate_real" >&2
    return 2
  fi
  if ! y2k_is_disk_backed_filesystem "$filesystem_type"; then
    echo "FAIL Resource smoke run parent filesystem is not on the disk-backed allowlist ($filesystem_type): $candidate_real" >&2
    return 2
  fi

  if ! run_root="$(mktemp -d -- "$candidate_real/$prefix.XXXXXX" 2>/dev/null)"; then
    echo "FAIL Could not create resource smoke run root under the disk-backed parent: $candidate_real" >&2
    return 2
  fi
  printf '%s\n' "$run_root"
}
