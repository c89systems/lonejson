#!/usr/bin/env bash
set -euo pipefail

# These fixture invocations select their own release presets.
unset RELEASE_BUILD_PRESETS MAKEFLAGS GNUMAKEFLAGS

# Prerelease proves the ordinary and binary graph. Only final release adds the
# focused version fixture, clean, and all-component source reconstruction.

repo_root=$1
makefile="$repo_root/Makefile"
cmakelists="$repo_root/CMakeLists.txt"

# Execute both standalone aliases with only a source artifact in an isolated
# parent tree. Heavy build/smoke work is recorded; checksum generation uses the
# real strict inventory so an accidental request for a full manifest fails.
mkdir -p "$repo_root/build"
workspace=$(mktemp -d "$repo_root/build/test-release-graph.XXXXXX")
trap 'rm -rf "$workspace"' EXIT
source_root="$workspace/source-only"
mkdir -p "$source_root/scripts" "$source_root/cmake" "$workspace/source-bin"
cp "$makefile" "$source_root/Makefile"
cp "$repo_root/scripts/require_build_workspace.sh" "$source_root/scripts/"
cp "$repo_root/cmake/"{package_checksums,release_artifacts,lonejson_dist_dir,lonejson_build_workspace}.cmake "$source_root/cmake/"
cat >"$source_root/scripts/release_version.sh" <<'SH'
#!/usr/bin/env bash
if [[ ${1:-} == --check-package && ${TEST_DIRTY_LUA_SOURCE:-0} == 1 ]]; then
  printf 'dirty tagged source\n' >&2
  exit 1
fi
printf '1.2.3\n'
SH
printf '#!/usr/bin/env bash\nexit 1\n' >"$source_root/scripts/osxcross_available.sh"
printf '#!/usr/bin/env bash\nprintf "x86_64-linux-gnu\\n"\n' >"$source_root/scripts/detect_native_target.sh"
printf '#!/usr/bin/env bash\nexit 0\n' >"$source_root/scripts/cpkt-toolchains.sh"
cat >"$source_root/scripts/test_release_from_source.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == "$SOURCE_SMOKE_ROOT" && -f "$2" ]]
printf 'source smoke\n' >>"$SOURCE_SMOKE_EVENTS"
[[ ${SOURCE_SMOKE_FAIL:-0} == 0 ]]
SH
cat >"$workspace/source-bin/cmake" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'cmake %s\n' "$*" >>"$SOURCE_SMOKE_EVENTS"
case "$1" in
  --preset) exit 0 ;;
  --build)
    case "$3" in
      package-source)
        mkdir -p "$SOURCE_SMOKE_ROOT/dist"
        printf source >"$SOURCE_SMOKE_ROOT/dist/lonejson-1.2.3.tar.gz" ;;
      package-checksums)
        exec "$SOURCE_SMOKE_CMAKE" -D "LONEJSON_ROOT=$SOURCE_SMOKE_ROOT" \
          -D LONEJSON_VERSION=1.2.3 -D "LONEJSON_RELEASE_TARGETS=$LONEJSON_RELEASE_TARGETS" \
          -P "$SOURCE_SMOKE_ROOT/cmake/package_checksums.cmake" ;;
      *) exit 91 ;;
    esac ;;
  *) exit 92 ;;
esac
SH
chmod +x "$source_root/scripts/"*.sh "$workspace/source-bin/cmake"
export SOURCE_SMOKE_ROOT="$source_root" SOURCE_SMOKE_EVENTS="$workspace/source-events"
export SOURCE_SMOKE_CMAKE="$(command -v cmake)"
for target in package-source-smoke release-source-smoke; do
  : >"$SOURCE_SMOKE_EVENTS"
  if ! PATH="$workspace/source-bin:$PATH" make -s -C "$source_root" "$target" LUA=lua >"$workspace/source-output" 2>&1; then
    cat "$workspace/source-output" >&2; exit 1
  fi
  [[ $(grep -cx 'source smoke' "$SOURCE_SMOKE_EVENTS") == 1 ]]
  ! grep -F 'package-checksums' "$SOURCE_SMOKE_EVENTS"
  [[ -f "$source_root/dist/lonejson-1.2.3.tar.gz" ]]
  [[ ! -e "$source_root/dist/lonejson-1.2.3-CHECKSUMS" ]]
done
: >"$SOURCE_SMOKE_EVENTS"
if PATH="$workspace/source-bin:$PATH" SOURCE_SMOKE_FAIL=1 \
    make -s -C "$source_root" package-source-smoke LUA=lua >"$workspace/source-failed" 2>&1; then
  printf 'standalone source smoke ignored a reconstruction failure\n' >&2; exit 1
fi
grep -Fx 'source smoke' "$SOURCE_SMOKE_EVENTS" >/dev/null
! grep -F 'package-checksums' "$SOURCE_SMOKE_EVENTS"

# A failed tag check must precede all staging work. Removing a document must
# also invalidate an existing stage even though the file left the wildcard.
mkdir -p "$source_root/"{docs,src/lua,src/impl}
cat >"$source_root/scripts/stage_lua_rock_sources.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
rm -rf -- "$2"
mkdir -p "$2"
cp -R "$1/docs" "$2/"
SH
chmod +x "$source_root/scripts/stage_lua_rock_sources.sh"
lua_stage="$source_root/build/packaging/lua/lonejson-1.2.3"
printf 'guide\n' >"$source_root/docs/guide.md"
printf 'draft\n' >"$source_root/docs/draft.md"
if TEST_DIRTY_LUA_SOURCE=1 make -s -C "$source_root" "$lua_stage" LUA_ROCK_SOURCES= \
    >"$workspace/dirty-lua-stage.log" 2>&1; then
  printf 'Lua staging accepted dirty tagged source\n' >&2; exit 1
fi
grep -F 'dirty tagged source' "$workspace/dirty-lua-stage.log" >/dev/null
[[ ! -e "$lua_stage" ]]
make -s -C "$source_root" "$lua_stage" LUA_ROCK_SOURCES=
[[ -f "$lua_stage/docs/draft.md" ]]
rm "$source_root/docs/draft.md"
make -s -C "$source_root" "$lua_stage" LUA_ROCK_SOURCES=
[[ -f "$lua_stage/docs/guide.md" && ! -e "$lua_stage/docs/draft.md" ]]

require_text() {
  local text=$1
  if ! grep -F -- "$text" "$makefile" >/dev/null; then
    printf 'missing required Makefile text: %s\n' "$text" >&2
    exit 1
  fi
}

reject_text() {
  local text=$1
  if grep -F -- "$text" "$makefile" >/dev/null; then
    printf 'forbidden Makefile text: %s\n' "$text" >&2
    exit 1
  fi
}

require_text 'release-pipeline'
require_text 'prerelease: release-pipeline'
require_text 'prerelease-hardening: bench-check-preflight prerelease'
require_text '+$(TIME_STEP) hardening/bench-check $(MAKE) bench-check'
reject_text '+$(TIME_STEP) prerelease/bench-check $(MAKE) bench-check'
require_text 'release-pipeline:'
require_text '+$(TIME_STEP) prerelease/format $(MAKE) format-check'
require_text '+$(TIME_STEP) prerelease/test $(MAKE) test'
reject_text 'LONEJSON_TEST_ALL_HOST_CURL'
require_text '+$(TIME_STEP) prerelease/release-matrix $(MAKE) release-matrix'
require_text '+$(TIME_STEP) release/source-smoke $(MAKE) package-source-smoke'
require_text '+$(TIME_STEP) release/package-checksums $(MAKE) package-checksums'
require_text '+$(TIME_STEP) release/package-verify $(MAKE) package-verify'
require_text 'verify-release-privacy: package-verify'
require_text 'lifecycle-version-contract:'
require_text 'bash ./scripts/check_release_identity.sh'
require_text 'release:'
require_text '+$(TIME_STEP) release/version-contract $(MAKE) lifecycle-version-contract'
require_text '+$(TIME_STEP) release/baselines $(MAKE) release-baseline-check'
require_text '+$(TIME_STEP) release/clean $(MAKE) clean'
require_text '+$(TIME_STEP) release/pipeline $(MAKE) release-pipeline'

reject_text 'prerelease: test-all'
reject_text '+$(TIME_STEP) release/prerelease'
reject_text '+$(TIME_STEP) release/release-matrix'
require_text '+$(TIME_STEP) bench-check $(MAKE) bench-check'
reject_text './scripts/verify_release_privacy.sh "$(RELEASE_CHECKSUMS)"'

if grep -F 'NAME lonejson_release_version_override_tests' "$cmakelists" >/dev/null; then
  printf 'lifecycle version contract must not be registered as a CTest test\n' >&2
  exit 1
fi

line_number() {
  local text=$1
  grep -nF -- "$text" "$makefile" | head -n 1 | cut -d: -f1
}

format_line=$(line_number '+$(TIME_STEP) prerelease/format $(MAKE) format-check')
test_line=$(line_number '+$(TIME_STEP) prerelease/test $(MAKE) test')
matrix_line=$(line_number '+$(TIME_STEP) prerelease/release-matrix $(MAKE) release-matrix')
source_smoke_line=$(line_number '+$(TIME_STEP) release/source-smoke $(MAKE) package-source-smoke')
package_checksums_line=$(line_number '+$(TIME_STEP) release/package-checksums $(MAKE) package-checksums')
package_verify_line=$(line_number '+$(TIME_STEP) release/package-verify $(MAKE) package-verify')
clean_line=$(line_number '+$(TIME_STEP) release/clean $(MAKE) clean')
version_contract_line=$(line_number '+$(TIME_STEP) release/version-contract $(MAKE) lifecycle-version-contract')
baseline_line=$(line_number '+$(TIME_STEP) release/baselines $(MAKE) release-baseline-check')
pipeline_line=$(line_number '+$(TIME_STEP) release/pipeline $(MAKE) release-pipeline')

if (( format_line >= test_line || test_line >= matrix_line )); then
  printf 'release-pipeline must run format, native proof, then the binary matrix\n' >&2
  exit 1
fi

if (( version_contract_line >= baseline_line || baseline_line >= clean_line || clean_line >= pipeline_line || pipeline_line >= source_smoke_line || source_smoke_line >= package_checksums_line || package_checksums_line >= package_verify_line )); then
  printf 'release must check identity and baselines before clean, pipeline and packaging\n' >&2
  exit 1
fi

# The incremental binary rehearsal must not reconstruct the all-component source.
if grep -F 'cmake --build --preset package-source' "$repo_root/scripts/run_release_matrix.sh" >/dev/null; then
  printf 'binary matrix must not reconstruct the source archive\n' >&2; exit 1
fi

# Execute the real public targets with recording sub-makes. A failed version
# contract must prevent clean and every later release command.
cat >"$workspace/make" <<'MOCK_MAKE'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$1" >>"$TEST_RELEASE_GRAPH_LOG"
if [[ "$1" == "${TEST_RELEASE_GRAPH_FAIL:-}" ]]; then exit 19; fi
if [[ -n ${TEST_FINAL_RELEASE_PRESETS:-} ]]; then
  case "$1" in
    test)
      if [[ ${RELEASE_BUILD_PRESETS+x} ]]; then
        printf 'final release leaked RELEASE_BUILD_PRESETS into the native test step\n' >&2
        exit 1
      fi ;;
    release-matrix-build|package-checksums|package-verify)
      if [[ ${2:-} != "RELEASE_BUILD_PRESETS=$TEST_FINAL_RELEASE_PRESETS" ]]; then
        printf 'final release step %s did not receive the complete inventory\n' "$1" >&2
        exit 1
      fi ;;
  esac
fi
if [[ "$1" == release-pipeline ]]; then
  exec "$TEST_REAL_MAKE" -s -C "$TEST_REPO_ROOT" MAKE="$0" TIME_STEP="$TEST_TIME_STEP" release-pipeline
fi
MOCK_MAKE
cat >"$workspace/time" <<'MOCK_TIME'
#!/usr/bin/env bash
shift
exec "$@"
MOCK_TIME
chmod +x "$workspace/make" "$workspace/time"
export TEST_RELEASE_GRAPH_LOG="$workspace/graph"
export TEST_REAL_MAKE="$(command -v make)" TEST_REPO_ROOT="$repo_root" TEST_TIME_STEP="$workspace/time"
native_proof=(deps-host format-check test asan tsan valgrind test-e2e fuzz-smoke)
proof=("${native_proof[@]}" release-matrix)
make -s -C "$repo_root" MAKE="$workspace/make" TIME_STEP="$workspace/time" release-matrix
printf '%s\n' release-matrix-build package-binary-checksums package-verify-binary >"$workspace/expected"
diff -u "$workspace/expected" "$workspace/graph"
: >"$workspace/graph"
make -s -C "$repo_root" MAKE="$workspace/make" TIME_STEP="$workspace/time" prerelease
printf '%s\n' "${proof[@]}" >"$workspace/expected"
diff -u "$workspace/expected" "$workspace/graph"
: >"$workspace/graph"
TEST_FINAL_RELEASE_PRESETS='x86_64-linux-gnu-release x86_64-linux-musl-release aarch64-linux-gnu-release aarch64-linux-musl-release armhf-linux-gnu-release armhf-linux-musl-release arm64-apple-darwin-release' \
  make -s -C "$repo_root" MAKE="$workspace/make" TIME_STEP="$workspace/time" release
printf '%s\n' lifecycle-version-contract release-baseline-check clean release-pipeline "${native_proof[@]}" release-matrix-build package-source-smoke package-checksums package-verify >"$workspace/expected"
diff -u "$workspace/expected" "$workspace/graph"
: >"$workspace/graph"
if TEST_RELEASE_GRAPH_FAIL=lifecycle-version-contract make -s -C "$repo_root" MAKE="$workspace/make" TIME_STEP="$workspace/time" release >"$workspace/failure.log" 2>&1; then
  printf 'release continued after failed version contract\n' >&2; exit 1
fi
printf '%s\n' lifecycle-version-contract >"$workspace/expected"
diff -u "$workspace/expected" "$workspace/graph"

# Every proof stage is executed once, and every failure prevents later stages.
baseline_c=$(git -C "$repo_root" ls-files 'perflogs/hosts/*/baseline.json' | head -n 1)
baseline_lua="${baseline_c%/baseline.json}/lua/baseline.json"
mkdir -p "$source_root/bench" "$source_root/perflogs/test/lua"
cp "$repo_root/bench/lonejson_measure.h" "$repo_root/bench/workloads.tsv" "$source_root/bench/"
cp "$repo_root/cmake/check_benchmark_baselines.cmake" "$source_root/cmake/"
fixture_samples='{}'
for index in {2..399}; do fixture_samples+=',{}'; done
fixture_reference=$(printf '{"method":"whole-suite-mean","source_revision":"fixture","source_src_tree":"0000000000000000000000000000000000000000","source_include_tree":"0000000000000000000000000000000000000000","source_lua_tree":"0000000000000000000000000000000000000000","implementation_count":1,"host":"fixture","compiler":"fixture","toolchain":"fixture","affinity":"fixture","sample_count":399,"process_count":399,"samples_per_process":1,"warmup_count":1,"target_sample_ns":12000000,"confidence_pct":95,"max_relative_error_pct":5,"max_drift_pct":5,"results":[{"name":"validate/corpus/lonejson","target_sample_ns":1500000,"mismatch_count":0,"cv_pct":0,"drift_pct":0,"relative_error_pct":0,"drift_ci_low_pct":0,"drift_ci_high_pct":0,"mib_per_sec_low":1,"mib_per_sec_high":1,"samples":[%s]}]}' "$fixture_samples")
printf '%s\n' "$fixture_reference" >"$source_root/perflogs/test/baseline.json"
cp "$source_root/perflogs/test/baseline.json" "$source_root/perflogs/test/lua/baseline.json"
git -C "$source_root" init -q
git -C "$source_root" config user.name 'Benchmark fixture'
git -C "$source_root" config user.email fixture@example.invalid
git -C "$source_root" add perflogs
git -C "$source_root" commit -q -m 'test(bench): record compatible reference fixtures'
make -s -C "$source_root" release-baseline-check \
  PERF_BASELINE="$source_root/perflogs/test/baseline.json" LUA_PERF_BASELINE="$source_root/perflogs/test/lua/baseline.json"
printf '{}\n' >"$source_root/perflogs/test/baseline.json"
if make -s -C "$source_root" release-baseline-check \
    PERF_BASELINE="$source_root/perflogs/test/baseline.json" LUA_PERF_BASELINE="$source_root/perflogs/test/lua/baseline.json" \
    >"$workspace/incompatible.log" 2>&1; then
  printf 'release accepted an incompatible measurement reference\n' >&2; exit 1
fi
grep -F 'incompatible benchmark reference' "$workspace/incompatible.log" >/dev/null
for lane in c lua; do
  c_path="$repo_root/$baseline_c" lua_path="$repo_root/$baseline_lua"
  if [[ "$lane" == c ]]; then c_path="$workspace/missing.json";
  else lua_path="$workspace/missing.json"; fi
  if make -s -C "$repo_root" release-baseline-check PERF_BASELINE="$c_path" \
      LUA_PERF_BASELINE="$lua_path" >"$workspace/baselines.log" 2>&1; then
    printf 'release accepted a missing %s benchmark baseline\n' "$lane" >&2; exit 1
  fi
  grep -F 'missing frozen release benchmark baseline' "$workspace/baselines.log" >/dev/null
done
printf '{}\n' >"$workspace/untracked.json"
if make -s -C "$repo_root" release-baseline-check \
    PERF_BASELINE="$workspace/untracked.json" LUA_PERF_BASELINE="$repo_root/$baseline_lua" \
    >"$workspace/baselines.log" 2>&1; then
  printf 'release accepted an uncommitted benchmark baseline\n' >&2; exit 1
fi
grep -F 'must be recorded in HEAD' "$workspace/baselines.log" >/dev/null

bench_fixture="$source_root/perflogs/hosts/fixture"
mkdir -p "$bench_fixture/lua"
cp "$repo_root/scripts/benchmark.sh" "$source_root/scripts/"
printf '%s\n' "$fixture_reference" >"$bench_fixture/baseline.json"
cp "$bench_fixture/baseline.json" "$bench_fixture/lua/baseline.json"
for target in test-all prerelease-hardening; do
  : >"$workspace/graph"
  if make -s -C "$source_root" MAKE="$workspace/make" TIME_STEP="$workspace/time" \
      PERF_HOST_ID=fixture LONEJSON_BENCH_RECONSTRUCT_REFERENCE=1 "$target" \
      >"$workspace/reference.log" 2>&1; then
    printf '%s accepted unavailable reference trees\n' "$target" >&2; exit 1
  fi
  grep -F 'frozen implementation Git tree is unavailable' "$workspace/reference.log"
  [[ ! -s "$workspace/graph" ]]
done
fixture_tree=$(git -C "$source_root" rev-parse 'HEAD^{tree}')
printf '%s\n' "${fixture_reference//0000000000000000000000000000000000000000/$fixture_tree}" >"$bench_fixture/baseline.json"
cp "$bench_fixture/baseline.json" "$bench_fixture/lua/baseline.json"
if cmake "-DPOLICY_HEADER=$source_root/bench/lonejson_measure.h" \
    "-DC_BASELINE=$bench_fixture/baseline.json" "-DLUA_BASELINE=$bench_fixture/lua/baseline.json" \
    "-DREFERENCE_REPOSITORY=$source_root/bench" -P "$source_root/cmake/check_benchmark_baselines.cmake" \
    >"$workspace/reference.log" 2>&1; then
  printf 'benchmark preflight accepted a source directory inside another checkout\n' >&2; exit 1
fi
grep -F 'benchmark reference reconstruction requires an owning Git checkout' "$workspace/reference.log"

for target in prerelease prerelease-hardening; do
  : >"$workspace/graph"
  make -s -C "$source_root" MAKE="$workspace/make" TIME_STEP="$workspace/time" \
    PERF_HOST_ID=fixture LONEJSON_BENCH_RECONSTRUCT_REFERENCE=1 "$target"
  printf '%s\n' "${proof[@]}" >"$workspace/expected"
  if [[ "$target" == prerelease-hardening ]]; then
    printf '%s\n' bench-check >>"$workspace/expected"
  fi
  diff -u "$workspace/expected" "$workspace/graph"
done
: >"$workspace/graph"
if TEST_RELEASE_GRAPH_FAIL=bench-check make -s -C "$source_root" \
    MAKE="$workspace/make" TIME_STEP="$workspace/time" PERF_HOST_ID=fixture \
    LONEJSON_BENCH_RECONSTRUCT_REFERENCE=1 prerelease-hardening >"$workspace/failure.log" 2>&1; then
  printf 'prerelease-hardening ignored a benchmark failure\n' >&2; exit 1
fi
printf '%s\n' "${proof[@]}" bench-check >"$workspace/expected"
diff -u "$workspace/expected" "$workspace/graph"
for index in "${!proof[@]}"; do
  : >"$workspace/graph"
  if TEST_RELEASE_GRAPH_FAIL="${proof[index]}" make -s -C "$repo_root" \
      MAKE="$workspace/make" TIME_STEP="$workspace/time" prerelease >"$workspace/failure.log" 2>&1; then
    printf 'prerelease continued after failed %s\n' "${proof[index]}" >&2; exit 1
  fi
  printf '%s\n' "${proof[@]:0:index+1}" >"$workspace/expected"
  diff -u "$workspace/expected" "$workspace/graph"
done

release_steps=(lifecycle-version-contract release-baseline-check clean release-pipeline "${native_proof[@]}" release-matrix-build package-source-smoke package-checksums package-verify)
for index in "${!release_steps[@]}"; do
  : >"$workspace/graph"
  if TEST_RELEASE_GRAPH_FAIL="${release_steps[index]}" make -s -C "$repo_root" \
      MAKE="$workspace/make" TIME_STEP="$workspace/time" release >"$workspace/failure.log" 2>&1; then
    printf 'release continued after failed %s\n' "${release_steps[index]}" >&2; exit 1
  fi
  printf '%s\n' "${release_steps[@]:0:index+1}" >"$workspace/expected"
  diff -u "$workspace/expected" "$workspace/graph"
done

# Slice verification selects core/header/ABI checks without full builds or
# world gates. Recording tools exercise the actual public recipe.
mkdir -p "$workspace/bin"
for tool in cmake ctest; do
  cat >"$workspace/bin/$tool" <<'TOOL'
#!/usr/bin/env bash
name=${0##*/}
printf '%s %s\n' "$name" "$*" >>"$TEST_RELEASE_GRAPH_LOG"
[[ "$name" != "${TEST_SLICE_FAIL:-}" ]]
TOOL
  chmod +x "$workspace/bin/$tool"
done
: >"$workspace/graph"
PATH="$workspace/bin:$PATH" make -s -C "$repo_root" MAKE="$workspace/make" finalize-slice
cat >"$workspace/expected" <<'EXPECTED'
format
cmake --build --preset debug --target lonejson_tests lonejson_value_visitor_stream_tests lonejson_map_cache_no_tls_tests lonejson_short_names_tests lonejson_short_names_disabled_tests lonejson_static_link_tests lonejson_shared_link_tests
ctest --no-tests=error --preset debug --output-on-failure -R ^lonejson_(tests|value_visitor_stream_tests|map_cache_no_tls_tests|short_names_tests|short_names_disabled_tests|static_link_tests|shared_link_tests|single_header_version_tests|single_header_release_version_tests|library_exports_tests)$
abi-check
lua-test
EXPECTED
diff -u "$workspace/expected" "$workspace/graph"
cp "$workspace/expected" "$workspace/slice-expected"
for tool in cmake ctest; do
  : >"$workspace/graph"
  if PATH="$workspace/bin:$PATH" TEST_SLICE_FAIL="$tool" make -s -C "$repo_root" \
      MAKE="$workspace/make" finalize-slice >"$workspace/failure.log" 2>&1; then
    printf 'finalize-slice ignored failed %s\n' "$tool" >&2; exit 1
  fi
  count=2; [[ "$tool" != ctest ]] || count=3
  head -n "$count" "$workspace/slice-expected" >"$workspace/expected"
  diff -u "$workspace/expected" "$workspace/graph"
done

# The ABI target owns ABI checks and downstream advice, outside release recipes.
: >"$workspace/graph"
PATH="$workspace/bin:$PATH" make -s -o toolchains-host -C "$repo_root" \
  RELEASE_BUILD_PRESETS=x86_64-linux-gnu-release abi-check
cat >"$workspace/expected" <<EXPECTED
cmake --preset debug -DLONEJSON_RELEASE_TARGETS=x86_64-linux-gnu
cmake --build --preset debug --target lonejson_shared
ctest --no-tests=error --preset debug --output-on-failure -R ^lonejson_(shared_soversion_tests|header_abi_version_tests)$
cmake -DLONEJSON_ROOT=$repo_root -P cmake/report_downstream_abi.cmake
EXPECTED
diff -u "$workspace/expected" "$workspace/graph"
for tool in cmake ctest; do
  : >"$workspace/graph"
  if PATH="$workspace/bin:$PATH" TEST_SLICE_FAIL="$tool" make -s \
      -o toolchains-host -C "$repo_root" abi-check >"$workspace/failure.log" 2>&1; then
    printf 'abi-check ignored failed %s\n' "$tool" >&2; exit 1
  fi
  ! grep -F 'report_downstream_abi.cmake' "$workspace/graph"
done
