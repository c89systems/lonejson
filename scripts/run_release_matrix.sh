#!/usr/bin/env bash

set -euo pipefail

repo_root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
preflight=0
if [[ ${1:-} == --preflight ]]; then preflight=1; shift; fi
[[ $# == 0 ]] || { printf 'usage: %s [--preflight]\n' "$0" >&2; exit 2; }

require_command() {
    if ! command -v "$1" >/dev/null 2>&1; then
        printf 'missing required command: %s\n' "$1" >&2
        exit 1
    fi
}

configure_release_target() {
    preset="$1"
    target_id="$2"

    bundle_root="$repo_root/.cache/cpkt/$target_id/root"
    if [ ! -f "$bundle_root/lib/cmake/CURL/CURLConfig.cmake" ]; then
        printf 'missing cpkt CURL CMake package for %s under %s\n' "$target_id" "$bundle_root/lib/cmake/CURL" >&2
        exit 1
    fi
    "$repo_root/scripts/time_step.sh" "matrix/$preset/configure" cmake --preset "$preset" \
        -D "LONEJSON_RELEASE_TARGETS=$targets" \
        -D LONEJSON_BUILD_WITH_CURL=ON \
        -D LONEJSON_BUILD_WITH_OPENSSL=ON \
        -D LONEJSON_BUILD_WITH_JWT=ON \
        -D LONEJSON_BUILD_WITH_OIDC=ON \
        -D LONEJSON_CPKT_ROOT="$bundle_root"
}

run_target() {
    local target_id=$1 preset="$1-release"

    printf '\n== %s ==\n' "$preset"
    configure_release_target "$preset" "$target_id"
    "$repo_root/scripts/time_step.sh" "matrix/$preset/build" cmake --build --preset "$preset"
    if [[ "$target_id" != arm64-apple-darwin ]]; then
        "$repo_root/scripts/time_step.sh" "matrix/$preset/test" ctest --no-tests=error --preset "$preset" --output-on-failure
    fi
    if [[ "$target_id" == arm64-apple-darwin ]]; then
        "$repo_root/scripts/time_step.sh" "matrix/$preset/package" cmake --build --preset "$preset" --target package-darwin-smoke-bundle
    else
        "$repo_root/scripts/time_step.sh" "matrix/$preset/package" cmake --build --preset "package-archive-$target_id"
    fi
}

require_command cmake
require_command ctest
require_command make
require_command ninja
require_command luarocks
require_command pkg-config
require_command zip
require_command unzip
require_command cmp
"$repo_root/scripts/verify_release_artifacts.sh" --check-tools

# LuaRocks and host-tooling checks compile host modules against the configured
# build tree. They are exercised by the native release target, but cannot link
# a foreign target library; QEMU coverage below still executes every runnable
# target test and package check.

darwin_toolchain=
if darwin_description="$("$repo_root/scripts/osxcross_available.sh" 2>/dev/null)"; then
    darwin_toolchain="$(printf '%s\n' "$darwin_description" | sed -n 's/^cc=//p')"
fi

cd "$repo_root"

available_targets="x86_64-linux-gnu;x86_64-linux-musl;aarch64-linux-gnu;aarch64-linux-musl;armhf-linux-gnu;armhf-linux-musl"
if [[ -x "$darwin_toolchain" ]]; then available_targets+=";arm64-apple-darwin"; fi
targets=${LONEJSON_RELEASE_TARGETS-$available_targets}
IFS=';' read -r -a target_ids <<<"$targets"
if (( ${#target_ids[@]} == 0 )); then
    printf 'release target inventory is empty\n' >&2
    exit 1
fi
host_target=$("$repo_root/scripts/detect_native_target.sh")
for target_id in "${target_ids[@]}"; do
    if [[ $preflight == 1 && "$target_id" == arm64-apple-darwin ]]; then
        # The resolver can prepare host MIG for an explicit Darwin selection.
        continue
    fi
    if [[ ";$available_targets;" != *";$target_id;"* ]]; then
        printf 'release target unavailable: %s\n' "$target_id" >&2
        exit 1
    fi
    if [[ "$target_id" != "$host_target" && "$target_id" == *-linux-* ]]; then
        arch=${target_id%%-*}
        require_command "qemu-${arch/#armhf/arm}"
    fi
done

dependency_targets=("${target_ids[@]}")
if [[ ";$targets;" != *";$host_target;"* ]]; then
    dependency_targets=("$host_target" "${dependency_targets[@]}")
fi

if [[ $preflight == 1 ]]; then
    for target_id in "${dependency_targets[@]}"; do
        "$repo_root/scripts/cpkt-toolchains.sh" ensure "$target_id"
        if [[ "$target_id" == arm64-apple-darwin ]]; then
            "$repo_root/scripts/osxcross_available.sh" >/dev/null
        fi
    done
    printf 'Release matrix preflight completed successfully.\n'
    exit 0
fi

for target_id in "${dependency_targets[@]}"; do
    "$repo_root/scripts/deps.sh" "$target_id"
done
cmake --preset host "-DLONEJSON_RELEASE_TARGETS=$targets" \
    "-DLONEJSON_CPKT_ROOT=$repo_root/.cache/cpkt/$host_target/root"
for target_id in "${target_ids[@]}"; do
    if [[ "$target_id" == arm64-apple-darwin ]]; then
        darwin_tool_bin="$(dirname -- "$darwin_toolchain")"
        PATH="$darwin_tool_bin:$PATH" run_target "$target_id"
    else
        run_target "$target_id"
    fi
done

"$repo_root/scripts/time_step.sh" matrix/single-header cmake --build --preset package-single-header
"$repo_root/scripts/time_step.sh" matrix/lua-products make release-lua-artifacts
