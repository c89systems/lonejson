#!/usr/bin/env bash
set -euo pipefail
repo_root=${1:?repository root required}
skill_dir="$repo_root/tools/lifecycle"
resolver="$repo_root/scripts/cpkt-toolchains.sh"
mkdir -p "$repo_root/build"
work=$(mktemp -d "$repo_root/build/toolchain-fixture.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
fail() { printf 'toolchain fixture: %s\n' "$*" >&2; exit 1; }

# An absent input must remain absent even when its path looks like a status line.
if CPKT_TOOLCHAIN_CACHE="$work/status=ready" "$resolver" env x86_64-linux-gnu > "$work/out" 2> "$work/err"; then
  fail 'cache pathname supplied readiness'
fi
[[ ! -s "$work/out" && ! -e "$work/status=ready" ]] || fail 'missing lookup generated state'

# A missing cache selection must fail before reporting paths or doing any work.
for mode in discover env ensure; do
  if env -u HOME -u XDG_CACHE_HOME -u CPKT_TOOLCHAIN_CACHE "$resolver" "$mode" x86_64-linux-gnu > "$work/out" 2> "$work/err"; then
    fail 'missing cache selection accepted'
  fi
  [[ ! -s "$work/out" ]] || fail 'missing cache selection reported paths'
  grep -q 'HOME or XDG_CACHE_HOME or CPKT_TOOLCHAIN_CACHE required' "$work/err" || fail 'wrong cache diagnostic'
done

# Hash file content: filename escaping must neither invalidate nor delete a hit.
source "$skill_dir/scripts/cpkt-archive-cache.sh"
archive="$work/archive\\name"
printf 'local archive fixture\n' > "$archive"
digest=$(printf 'local archive fixture\n' | sha256sum | awk '{print $1}')
[[ $(cpkt_cached_archive_sha256 "$archive") == "$digest" ]] || fail 'escaped filename changed digest'
[[ $(cpkt_select_cached_archive "$archive" "$digest") == "$archive" ]]
[[ -f "$archive" ]] || fail 'valid escaped-path hit deleted'
[[ $(cpkt_select_cached_archive "$work/renamed.tar.gz" "$digest") == "$archive" ]]
[[ ! -e "$work/renamed.tar.gz" ]]

# Overrides cannot borrow another checkout's generated state, including aliases.
mkdir -p "$work/other/build" "$work/owner/scripts" "$work/owner/.cache"
cp "$repo_root/scripts/require_cache_path.sh" "$work/owner/scripts/"
ln -s "$work/other/build" "$work/owner/.cache/borrowed"
for cache in "$work/other/build" "$work/owner/.cache/borrowed"; do
  if "$work/owner/scripts/require_cache_path.sh" "$cache" >"$work/out" 2>"$work/err"; then
    fail 'borrowed workspace accepted'
  fi
  grep -F 'cache must belong to this checkout' "$work/err" >/dev/null
done
"$work/owner/scripts/require_cache_path.sh" "$work/owner/.cache/owned cache"
printf 'Toolchain input rejection, cache reuse, and ownership checks passed\n'
