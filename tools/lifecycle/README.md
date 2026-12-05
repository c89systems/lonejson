These five scripts come from the `pkt-systems-cmake-lifecycle` helper collection
read on 2026-10-28. The archive helper and its Bootlin and AFL++ callers carry
a local change to use verified cache entries in place when archive names change.
Keep the scripts together and update them as one collection. Project entrypoints in
`scripts/` validate cache ownership and add native Apple discovery; CMake passes
this directory as `CPKT_LIFECYCLE_SCRIPTS_DIR` through compiler probes.
