#!/usr/bin/env bash
set -euo pipefail
repo_root=$1
mkdir -p "$repo_root/build"
work=$(mktemp -d "$repo_root/build/lifecycle-script-safety.XXXXXX")
trap 'rm -rf "$work"' EXIT
root="$work/repo"
mkdir -p "$root/scripts" "$root/build/retained" "$work/seeds"
for script in package deps fuzz require_build_workspace ensure_large_fixtures smoke_darwin_release; do
  cp "$repo_root/scripts/$script.sh" "$root/scripts/"
done
export TEST_LOG="$work/target.log"
# Invalid inputs must fail before touching retained results or running a target.
printf retained >"$root/build/retained/sentinel"
cat >"$work/target" <<'SH'
#!/bin/sh
printf called >>"$TEST_LOG"
echo lonejson-fuzz-no-core-v1
SH
chmod +x "$work/target"
reject() {
  local diagnostic=$1
  shift
  : >"$TEST_LOG"
  if "$@" >"$work/rejected.log" 2>&1; then
    cat "$work/rejected.log" >&2; echo 'unsafe request accepted' >&2; exit 1
  fi
  grep -F "$diagnostic" "$work/rejected.log" >/dev/null
  [[ ! -s "$TEST_LOG" ]]
  [[ $(cat "$root/build/retained/sentinel") == retained ]]
}
reject 'usage:' "$root/scripts/deps.sh" x86_64-linux-gnu extra
reject 'usage:' "$root/scripts/package.sh" extra
reject 'NAME must be a simple identifier' "$root/scripts/fuzz.sh" /bin/true 1 ../../retained "$work/target" "$work/seeds"
reject 'SECONDS must be a positive integer' "$root/scripts/fuzz.sh" /bin/true invalid valid "$work/target" "$work/seeds"
reject 'LONEJSON_FUZZ_EXECUTIONS must be a positive integer' env LONEJSON_FUZZ_EXECUTIONS=invalid \
  "$root/scripts/fuzz.sh" /bin/true 1 valid "$work/target" "$work/seeds"
reject 'Fuzz target does not provide process-local core isolation' \
  "$root/scripts/fuzz.sh" /bin/true 1 valid /bin/true "$work/seeds"
mkdir -p "$work/escaped"
ln -s "$work/escaped" "$root/build/fuzz"
reject 'refusing unsafe workspace' "$root/scripts/fuzz.sh" /bin/true 1 valid "$work/target" "$work/seeds"
reject 'refusing unsafe workspace' "$root/scripts/ensure_large_fixtures.sh" "$work/target" /dev/null "$work/escaped/fixtures"
reject 'usage:' "$root/scripts/smoke_darwin_release.sh" ../../retained
reject 'usage:' "$root/scripts/smoke_darwin_release.sh" debug unexpected
echo 'Lifecycle argument and workspace safety checks passed'
