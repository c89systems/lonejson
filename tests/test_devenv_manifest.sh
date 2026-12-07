#!/usr/bin/env bash
set -euo pipefail

repo_root=$(CDPATH= cd -- "$1" && pwd -P)
"$repo_root/scripts/require_build_workspace.sh" "$repo_root/build/devenv-manifest"
mkdir -p "$repo_root/build"
fixture=$(mktemp -d "$repo_root/build/devenv-manifest.XXXXXX")
trap 'rm -rf -- "$fixture"' EXIT
quoted_root="$fixture/checkout with \"quotes\""
for root in "$fixture/first" "$quoted_root"; do
  mkdir -p "$root/scripts"
  cp "$repo_root/scripts/"{devenv.sh,render_devenv.cmake,require_build_workspace.sh} "$root/scripts/"
  cp "$repo_root/devenv.yaml.in" "$root/"
done
manifest="$fixture/first/build/devenv/devenv.yaml"
devenv="$fixture/first/scripts/devenv.sh"
unset LONEJSON_OAUTH2_E2E_PORT LONEJSON_OIDC_E2E_PORT LONEJSON_API_FIXTURE_E2E_PORT
unset LONEJSON_NGINX_HTTP_E2E_PORT LONEJSON_NGINX_HTTPS_E2E_PORT

reject_ports() {
  local diagnostic=$1
  shift
  if env "$@" "$devenv" render >"$fixture/rejected.log" 2>&1; then
    printf 'Manifest renderer accepted invalid ports\n' >&2
    exit 1
  fi
  grep -F "$diagnostic" "$fixture/rejected.log"
  [[ ! -e "$manifest" ]]
}
for port in 0 80 65536 invalid; do
  reject_ports 'must be a port between 1024 and 65535' "LONEJSON_NGINX_HTTP_E2E_PORT=$port"
done
reject_ports 'must be distinct' LONEJSON_OAUTH2_E2E_PORT=30200 LONEJSON_OIDC_E2E_PORT=30200

first_pod=$(LONEJSON_OIDC_E2E_PORT=24000 "$devenv" render)
grep -Ex '[[:blank:]]*hostPort: 24000' "$manifest"
cp "$manifest" "$fixture/original.yaml"
if LONEJSON_OIDC_E2E_PORT=24001 "$devenv" render >"$fixture/rejected.log" 2>&1; then
  printf 'Manifest renderer overwrote the saved teardown manifest\n' >&2
  exit 1
fi
grep -F 'manifest already exists' "$fixture/rejected.log"
cmp "$fixture/original.yaml" "$manifest"

second_pod=$(LONEJSON_OIDC_E2E_PORT=24000 "$quoted_root/scripts/devenv.sh" render)
quoted_manifest="$quoted_root/build/devenv/devenv.yaml"
grep -Fx "  name: \"$first_pod\"" "$manifest"
grep -Fx "  name: \"$second_pod\"" "$quoted_manifest"
escaped_root=${quoted_root//\"/\\\"}
grep -F "hostPath: {path: \"$escaped_root/devenv\"" "$quoted_manifest"
if [[ "$first_pod" == "$second_pod" ]]; then
  printf 'Independent fixture roots share pod name %s\n' "$first_pod" >&2
  exit 1
fi
