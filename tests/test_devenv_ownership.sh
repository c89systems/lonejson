#!/usr/bin/env bash
set -euo pipefail

repo_root=$1
generated="$repo_root/build/devenv"
pod_name=$(sed -n 's/^  name: "\(.*\)"$/\1/p' "$generated/devenv.yaml")
[[ -n "$pod_name" ]]
devenv="$repo_root/scripts/devenv.sh"
pods=$("$devenv" ps)
grep -E "(^|[[:blank:]])$pod_name([[:blank:]]|$)" <<<"$pods"
if [[ ${LONEJSON_E2E_SERVICES_READY:-0} != 1 ]]; then
  if refusal=$(LONEJSON_E2E_KEEP_DEVSERVICES=1 "$devenv" up-owned 2>&1); then
    printf 'E2E startup accepted the running pod %s\n' "$pod_name" >&2
    exit 1
  fi
  grep -F "Cannot establish that pod $pod_name is absent" <<<"$refusal"
fi
for service in oauth2 oauth2-tls api-fixture sink nginx; do
  # Exercise each image's actual user namespace and effective writer identity.
  podman exec "$pod_name-$service" sh -c \
    'mkdir -p /state/ownership /tmp/ownership; printf state > /state/ownership/probe; printf temp > /tmp/ownership/probe'
  for area in state tmp; do
    [[ "$(stat -c %u "$generated/$area/$service/ownership/probe")" == "$(id -u)" ]]
  done
done
printf '%s\n' 'All five images wrote state and temporary files as the host user.'

# Exercise the real YAML parser with paths that JSON's surrogate escaping
# cannot represent in YAML. The unique fixture pod is never started.
fixture=$(mktemp -d "$generated/tmp/yaml-😀.XXXXXX")
trap 'rm -rf -- "$fixture"' EXIT
mkdir -p "$fixture/scripts"
cp "$repo_root/scripts/"{devenv.sh,render_devenv.cmake,require_build_workspace.sh} "$fixture/scripts/"
cp "$repo_root/devenv.yaml.in" "$fixture/"
cmake -P "$fixture/scripts/render_devenv.cmake" >/dev/null
fixture_generated="$fixture/build/devenv"
fixture_manifest="$fixture_generated/devenv.yaml"
podman kube down "$fixture_manifest"
printf '%s\n' 'Podman parsed the non-BMP checkout manifest.'

# A saved manifest that the real engine cannot parse must prevent state deletion.
mkdir "$fixture_generated/state"
printf '%s\n' 'owned state' >"$fixture_generated/state/probe"
printf '%s\n' 'apiVersion: [' >"$fixture_manifest"
if failure=$("$fixture/scripts/devenv.sh" reset 2>&1); then
  printf 'Reset accepted a failed Podman teardown\n' >&2
  exit 1
fi
grep -Fi 'yaml' <<<"$failure"
grep -Fx 'apiVersion: [' "$fixture_manifest"
grep -Fx 'owned state' "$fixture_generated/state/probe"
