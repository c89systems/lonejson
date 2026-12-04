include("${LONEJSON_ROOT}/cmake/lonejson_build_workspace.cmake")
get_filename_component(header_dir "${LONEJSON_SINGLE_HEADER_RELEASE_GZ}" DIRECTORY)
lonejson_require_build_workspace("${header_dir}")

include("${LONEJSON_ROOT}/cmake/lonejson_dist_dir.cmake")
lonejson_prepare_dist_dir()
lonejson_copy_artifact("${LONEJSON_SINGLE_HEADER_RELEASE_GZ}"
  "${LONEJSON_DIST_DIR}/lonejson-${LONEJSON_VERSION}.h.gz")
