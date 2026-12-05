#!/usr/bin/env bash
case ${BASH_SOURCE[0]} in
  */*) source "${BASH_SOURCE[0]%/*}/require-host-bash.sh" ;;
  *) source ./require-host-bash.sh ;;
esac || exit $?
# Foreground helpers inherit the caller's job group. The caller cancels the whole
# job, not one wrapper PID; process supervision is outside this helper's contract.

# Call archive lookup under the resolver's cache lock; the caller owns extraction.

cpkt_cached_archive_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum < "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 < "$1" | awk '{print $1}'
  else
    printf 'cpkt-archive-cache: sha256sum or shasum is required\n' >&2
    return 1
  fi
}

# Print the verified archive path, or the intended destination on a miss.
cpkt_select_cached_archive() (
  local destination=$1 expected=$2 candidate actual
  if [[ -f "$destination" ]]; then
    actual=$(cpkt_cached_archive_sha256 "$destination") || exit 1
    if [[ "$actual" == "$expected" ]]; then printf '%s\n' "$destination"; exit 0; fi
    printf 'cpkt-archive-cache: discarding corrupt cached archive: %s\n' "$destination" >&2
    rm -f -- "$destination" || exit 1
  fi
  for candidate in "$(dirname -- "$destination")"/*; do
    [[ -f "$candidate" ]] || continue
    case "${candidate##*/}" in .*|*.tmp.*|*.part-*) continue ;; esac
    actual=$(cpkt_cached_archive_sha256 "$candidate") || exit 1
    [[ "$actual" == "$expected" ]] || continue
    printf '%s\n' "$candidate"
    exit 0
  done
  printf '%s\n' "$destination"
)
