if(NOT LONEJSON_BUILD_WITH_CURL)
  message(FATAL_ERROR
    "package-archive requires LONEJSON_BUILD_WITH_CURL=ON; binary releases "
    "must include the lonejson_curl_* ABI")
endif()
if(NOT LONEJSON_BUILD_WITH_OPENSSL)
  message(FATAL_ERROR
    "package-archive requires LONEJSON_BUILD_WITH_OPENSSL=ON; binary releases "
    "must expose the OpenSSL provider integration surface")
endif()
if(NOT LONEJSON_BUILD_WITH_JWT)
  message(FATAL_ERROR
    "package-archive requires LONEJSON_BUILD_WITH_JWT=ON; binary releases "
    "must include the lonejson_jwt_* ABI")
endif()
if(NOT LONEJSON_BUILD_WITH_OIDC)
  message(FATAL_ERROR
    "package-archive requires LONEJSON_BUILD_WITH_OIDC=ON; binary releases "
    "must include the lonejson_oidc_* ABI")
endif()
include("${LONEJSON_ROOT}/cmake/lonejson_build_workspace.cmake")
set(package_stage_root "${LONEJSON_BINARY_DIR}/package/archive")
lonejson_require_build_workspace("${package_stage_root}")

if(NOT LONEJSON_CPKT_ROOT)
  message(FATAL_ERROR "package-archive requires LONEJSON_CPKT_ROOT for the pinned cpkt SDK")
endif()
include("${LONEJSON_ROOT}/cmake/cpkt_metadata.cmake")
lonejson_require_cpkt_identity("${LONEJSON_CPKT_ROOT}" "${LONEJSON_TARGET_ID}")

include("${LONEJSON_ROOT}/cmake/lonejson_target_tools.cmake")
lonejson_discover_target_tools()

set(archive_name "liblonejson-${LONEJSON_VERSION}-${LONEJSON_TARGET_ID}")
set(package_root "${package_stage_root}/${archive_name}")
file(REMOVE_RECURSE "${package_stage_root}")
lonejson_cpkt_sha256("${LONEJSON_TARGET_ID}" cpkt_sha256)
set(cpkt_url
    "${LONEJSON_CPKT_BASE_URL_DEFAULT}/cpkt-${LONEJSON_CPKT_PINNED_VERSION}-${LONEJSON_TARGET_ID}.tar.gz")
file(MAKE_DIRECTORY "${package_root}/include")
file(MAKE_DIRECTORY "${package_root}/lib")
file(MAKE_DIRECTORY "${package_root}/lib/cmake/lonejson")
file(MAKE_DIRECTORY "${package_root}/lib/pkgconfig")
file(MAKE_DIRECTORY "${package_root}/share/lonejson")
file(MAKE_DIRECTORY "${package_root}/share/doc/liblonejson")

execute_process(
  COMMAND "${CMAKE_COMMAND}" --install "${LONEJSON_BINARY_DIR}"
    --prefix "${package_root}" --config Release
  RESULT_VARIABLE install_result
)
if(NOT install_result EQUAL 0)
  message(FATAL_ERROR "failed to stage SDK install tree")
endif()

set(packaged_shared_lib "${package_root}/lib/${LONEJSON_SHARED_LIB_NAME}")
set(packaged_static_lib "${package_root}/lib/${LONEJSON_STATIC_LIB_NAME}")
if(DEFINED LONEJSON_STRIP AND NOT LONEJSON_STRIP STREQUAL "")
  if(NOT LONEJSON_TARGET_ID MATCHES "darwin")
    set(strip_shared_flag "--strip-unneeded")
    set(strip_static_flag "--strip-debug")
    execute_process(
      COMMAND "${LONEJSON_STRIP}" "${strip_shared_flag}" "${packaged_shared_lib}"
      RESULT_VARIABLE strip_shared_result
    )
    if(NOT strip_shared_result EQUAL 0)
      message(FATAL_ERROR "failed to strip ${packaged_shared_lib}")
    endif()
    execute_process(
      COMMAND "${LONEJSON_STRIP}" --enable-deterministic-archives
        "${strip_static_flag}" "${packaged_static_lib}"
      RESULT_VARIABLE strip_static_result
    )
    if(NOT strip_static_result EQUAL 0)
      message(FATAL_ERROR "failed to strip ${packaged_static_lib}")
    endif()
  endif()
endif()

if(DEFINED LONEJSON_SHARED_LINK_NAME
   AND NOT LONEJSON_SHARED_LINK_NAME STREQUAL ""
   AND NOT LONEJSON_SHARED_LINK_NAME STREQUAL LONEJSON_SHARED_LIB_NAME)
  file(CREATE_LINK "${LONEJSON_SHARED_LIB_NAME}"
    "${package_root}/lib/${LONEJSON_SHARED_LINK_NAME}"
    SYMBOLIC)
endif()

if(DEFINED LONEJSON_SHARED_SONAME
   AND DEFINED LONEJSON_SHARED_LIB_NAME
   AND NOT LONEJSON_SHARED_SONAME STREQUAL ""
   AND NOT LONEJSON_SHARED_SONAME STREQUAL LONEJSON_SHARED_LIB_NAME)
  file(CREATE_LINK "${LONEJSON_SHARED_LIB_NAME}"
    "${package_root}/lib/${LONEJSON_SHARED_SONAME}"
    SYMBOLIC)
endif()

set(dependencies_file "${package_root}/share/lonejson/dependencies.json")
set(dependency_entries "")
foreach(component IN ITEMS curl openssl)
  if(component STREQUAL "curl")
    set(component_version "${LONEJSON_CPKT_CURL_VERSION}")
    set(component_license "curl")
  else()
    set(component_version "${LONEJSON_CPKT_OPENSSL_VERSION}")
    set(component_license "Apache-2.0")
  endif()
  string(APPEND dependency_entries ",
    {
      \"name\": \"${component}\",
      \"version\": \"${component_version}\",
      \"target_id\": \"${LONEJSON_TARGET_ID}\",
      \"source_system\": \"cpkt\",
      \"source_url\": \"${cpkt_url}\",
      \"sha256\": \"${cpkt_sha256}\",
      \"archive_name\": \"cpkt-${LONEJSON_CPKT_PINNED_VERSION}-${LONEJSON_TARGET_ID}.tar.gz\",
      \"license\": \"${component_license}\",
      \"bundled\": false,
      \"external\": true,
      \"role\": \"optional-facade-consumer-requirement\"
    }")
endforeach()
file(WRITE "${dependencies_file}"
"{
  \"schema\": \"pkt.systems.dependencies.v1\",
  \"project\": \"lonejson\",
  \"version\": \"${LONEJSON_VERSION}\",
  \"target_id\": \"${LONEJSON_TARGET_ID}\",
  \"dependencies\": [
    {
      \"name\": \"cpkt\",
      \"version\": \"${LONEJSON_CPKT_PINNED_VERSION}\",
      \"target_id\": \"${LONEJSON_TARGET_ID}\",
      \"source_system\": \"GitHub release\",
      \"source_url\": \"${cpkt_url}\",
      \"sha256\": \"${cpkt_sha256}\",
      \"archive_name\": \"cpkt-${LONEJSON_CPKT_PINNED_VERSION}-${LONEJSON_TARGET_ID}.tar.gz\",
      \"license\": \"MIT\",
      \"bundled\": false,
      \"external\": false,
      \"role\": \"release-sdk-build-input\",
      \"provides\": [\"curl\", \"openssl\"]
    }${dependency_entries}
  ]
}")

# Record the first released version of the current ABI. Until the floor for a
# new ABI is recorded, versioned requests must start at the packaged version.
set(abi_first_release "${LONEJSON_VERSION}")
if(LONEJSON_ABI_VERSION STREQUAL "29" AND LONEJSON_VERSION VERSION_GREATER_EQUAL "0.49.0")
  set(abi_first_release "0.49.0")
endif()

set(pkgconfig_file "${package_root}/lib/pkgconfig/lonejson.pc")
file(WRITE "${pkgconfig_file}"
"prefix=\${pcfiledir}/../..
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include

Name: lonejson
Description: Strict C89 JSON parser, serializer, and streaming toolkit
Version: ${LONEJSON_VERSION}
Libs: -L\${libdir} -llonejson
Cflags: -I\${includedir}
")

set(pkgconfig_jwt_file "${package_root}/lib/pkgconfig/lonejson-jwt.pc")
file(WRITE "${pkgconfig_jwt_file}"
"prefix=\${pcfiledir}/../..
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include

Name: lonejson-jwt
Description: lonejson JWT/JWK/JWKS public API opt-in
Version: ${LONEJSON_VERSION}
Requires: lonejson >= ${abi_first_release}
Cflags: -DLONEJSON_WITH_JWT
")

set(pkgconfig_oidc_file "${package_root}/lib/pkgconfig/lonejson-oidc.pc")
file(WRITE "${pkgconfig_oidc_file}"
"prefix=\${pcfiledir}/../..
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include

Name: lonejson-oidc
Description: lonejson OAuth2/OIDC public API opt-in
Version: ${LONEJSON_VERSION}
Requires: lonejson >= ${abi_first_release}, lonejson-jwt >= ${abi_first_release}
Cflags: -DLONEJSON_WITH_OIDC
")

# The seek callback return codes first shipped in libcurl 7.19.5.
set(LONEJSON_CURL_MIN_VERSION "7.19.5")
set(pkgconfig_curl_file "${package_root}/lib/pkgconfig/lonejson-curl.pc")
file(WRITE "${pkgconfig_curl_file}"
"prefix=\${pcfiledir}/../..
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include

Name: lonejson-curl
Description: lonejson libcurl adapter opt-in
Version: ${LONEJSON_VERSION}
Requires: lonejson >= ${abi_first_release}, libcurl >= ${LONEJSON_CURL_MIN_VERSION}
Cflags: -DLONEJSON_WITH_CURL
")

set(pkgconfig_openssl_file "${package_root}/lib/pkgconfig/lonejson-openssl.pc")
file(WRITE "${pkgconfig_openssl_file}"
"prefix=\${pcfiledir}/../..
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include

Name: lonejson-openssl
Description: lonejson OpenSSL auth provider opt-in
Version: ${LONEJSON_VERSION}
Requires: lonejson >= ${abi_first_release}, lonejson-jwt >= ${abi_first_release}, openssl >= 3.0
Cflags: -DLONEJSON_WITH_OPENSSL
")

set(cmake_config_file "${package_root}/lib/cmake/lonejson/lonejsonConfig.cmake")
file(WRITE "${cmake_config_file}"
"get_filename_component(_lonejson_prefix \"\${CMAKE_CURRENT_LIST_DIR}/../../..\" ABSOLUTE)
set(lonejson_ABI_VERSION \"${LONEJSON_ABI_VERSION}\")

if(NOT TARGET lonejson::lonejson)
  add_library(lonejson::lonejson SHARED IMPORTED)
  set_target_properties(lonejson::lonejson PROPERTIES
    IMPORTED_LOCATION \"\${_lonejson_prefix}/lib/${LONEJSON_SHARED_LIB_NAME}\"
    INTERFACE_INCLUDE_DIRECTORIES \"\${_lonejson_prefix}/include\"
  )
endif()

if(NOT TARGET lonejson::lonejson_static)
  add_library(lonejson::lonejson_static STATIC IMPORTED)
  set_target_properties(lonejson::lonejson_static PROPERTIES
    IMPORTED_LOCATION \"\${_lonejson_prefix}/lib/${LONEJSON_STATIC_LIB_NAME}\"
    INTERFACE_INCLUDE_DIRECTORIES \"\${_lonejson_prefix}/include\"
  )
endif()

set(lonejson_jwt_FOUND TRUE)
set(lonejson_oidc_FOUND TRUE)
set(lonejson_curl_FOUND TRUE)
set(lonejson_openssl_FOUND TRUE)

if(lonejson_FIND_COMPONENTS)
  include(CMakeFindDependencyMacro)
endif()

if(NOT TARGET lonejson::jwt AND (NOT lonejson_FIND_COMPONENTS OR \"jwt\" IN_LIST lonejson_FIND_COMPONENTS OR \"oidc\" IN_LIST lonejson_FIND_COMPONENTS OR \"openssl\" IN_LIST lonejson_FIND_COMPONENTS))
  add_library(lonejson::jwt INTERFACE IMPORTED)
  set_target_properties(lonejson::jwt PROPERTIES
    INTERFACE_COMPILE_DEFINITIONS LONEJSON_WITH_JWT
  )
endif()

if(NOT TARGET lonejson::oidc AND (NOT lonejson_FIND_COMPONENTS OR \"oidc\" IN_LIST lonejson_FIND_COMPONENTS))
  add_library(lonejson::oidc INTERFACE IMPORTED)
  set_target_properties(lonejson::oidc PROPERTIES
    INTERFACE_COMPILE_DEFINITIONS LONEJSON_WITH_OIDC
    INTERFACE_LINK_LIBRARIES lonejson::jwt
  )
endif()

set(_lonejson_curl_version \"\")
if(TARGET CURL::libcurl)
  get_property(_lonejson_curl_version TARGET CURL::libcurl PROPERTY _LONEJSON_CURL_PROVIDER_VERSION)
endif()
if(\"curl\" IN_LIST lonejson_FIND_COMPONENTS AND
    (NOT TARGET CURL::libcurl OR _lonejson_curl_version MATCHES \"^FAILED_\"))
  # Early curl 8 configs reject versioned requests for major 7.
  if(_lonejson_curl_version MATCHES \"^FAILED_(CONFIG|MODULE)$\")
    # Retry the original mode. Another provider may reuse the failed target.
    set(_lonejson_curl_mode \"\${CMAKE_MATCH_1}\")
    find_package(CURL QUIET \${_lonejson_curl_mode})
  else()
    find_file(_lonejson_curl_find_module FindCURL.cmake PATHS \${CMAKE_MODULE_PATH}
      NO_DEFAULT_PATH NO_CMAKE_FIND_ROOT_PATH)
    if(NOT CMAKE_FIND_PACKAGE_PREFER_CONFIG AND (CURL_NO_CURL_CMAKE OR _lonejson_curl_find_module))
      set(_lonejson_curl_mode MODULE)
      find_package(CURL QUIET MODULE)
    else()
      # The stock FindCURL tries Config mode first. Keep its fallback separate
      # so a failed config cannot leave a target for FindCURL to reuse.
      set(_lonejson_curl_mode CONFIG)
      find_package(CURL QUIET CONFIG)
      if(NOT CURL_FOUND AND NOT TARGET CURL::libcurl)
        set(_lonejson_curl_mode MODULE)
        find_package(CURL QUIET MODULE)
      endif()
    endif()
    unset(_lonejson_curl_find_module CACHE)
  endif()
  if(NOT CURL_FOUND)
    set(_lonejson_curl_version \"FAILED_\${_lonejson_curl_mode}\")
  elseif(CURL_VERSION)
    set(_lonejson_curl_version \"\${CURL_VERSION}\")
  else()
    set(_lonejson_curl_version \"\${CURL_VERSION_STRING}\")
  endif()
  unset(_lonejson_curl_mode)
  if(TARGET CURL::libcurl)
    # Keep discovery results with the target, even if the caller changes scope.
    get_target_property(_lonejson_curl_target CURL::libcurl ALIASED_TARGET)
    if(NOT _lonejson_curl_target)
      set(_lonejson_curl_target CURL::libcurl)
    endif()
    set_property(TARGET \"\${_lonejson_curl_target}\" PROPERTY _LONEJSON_CURL_PROVIDER_VERSION \"\${_lonejson_curl_version}\")
    unset(_lonejson_curl_target)
  endif()
endif()
if(TARGET CURL::libcurl AND NOT _lonejson_curl_version MATCHES \"^FAILED_\")
  # A preloaded target can outlive the scope that resolved its version.
  # Its headers identify the provider without another package search.
  get_target_property(_lonejson_curl_includes CURL::libcurl INTERFACE_INCLUDE_DIRECTORIES)
  foreach(_lonejson_curl_include IN LISTS _lonejson_curl_includes)
    if(_lonejson_curl_include MATCHES \"^[$]<BUILD(_LOCAL)?_INTERFACE:([^<>]+)>$\")
      set(_lonejson_curl_include \"\${CMAKE_MATCH_2}\")
    endif()
    set(_lonejson_curl_header \"\${_lonejson_curl_include}/curl/curlver.h\")
    if(EXISTS \"\${_lonejson_curl_header}\")
      file(STRINGS \"\${_lonejson_curl_header}\" _lonejson_curl_define
        REGEX \"^#define[ \t]+LIBCURL_VERSION[ \t]+\" LIMIT_COUNT 1)
      if(_lonejson_curl_define)
        string(REGEX MATCH \"[0-9]+[.][0-9]+[.][0-9]+\" _lonejson_curl_version
          \"\${_lonejson_curl_define}\")
        break()
      endif()
    endif()
  endforeach()
  unset(_lonejson_curl_includes)
  unset(_lonejson_curl_include)
  unset(_lonejson_curl_header)
  unset(_lonejson_curl_define)
  if(_lonejson_curl_version AND _lonejson_curl_version VERSION_LESS ${LONEJSON_CURL_MIN_VERSION})
    set(lonejson_curl_FOUND FALSE)
  endif()
else()
  set(lonejson_curl_FOUND FALSE)
endif()
unset(_lonejson_curl_version)
if(lonejson_FIND_REQUIRED_curl AND NOT lonejson_curl_FOUND)
  set(lonejson_FOUND FALSE)
  set(lonejson_NOT_FOUND_MESSAGE
    \"The lonejson curl component requires libcurl ${LONEJSON_CURL_MIN_VERSION} or newer with the CURL::libcurl target.\")
  return()
endif()
if(lonejson_curl_FOUND AND NOT TARGET lonejson::curl)
  add_library(lonejson::curl INTERFACE IMPORTED)
  set_target_properties(lonejson::curl PROPERTIES
    INTERFACE_COMPILE_DEFINITIONS LONEJSON_WITH_CURL
    INTERFACE_LINK_LIBRARIES CURL::libcurl
  )
endif()

if(\"openssl\" IN_LIST lonejson_FIND_COMPONENTS)
  find_dependency(OpenSSL 3.0)
endif()
if(NOT TARGET lonejson::openssl AND (\"openssl\" IN_LIST lonejson_FIND_COMPONENTS OR TARGET OpenSSL::Crypto))
  add_library(lonejson::openssl INTERFACE IMPORTED)
  set_target_properties(lonejson::openssl PROPERTIES
    INTERFACE_COMPILE_DEFINITIONS LONEJSON_WITH_OPENSSL
    INTERFACE_LINK_LIBRARIES \"lonejson::jwt;OpenSSL::Crypto\"
  )
endif()

set(lonejson_FOUND TRUE)
set(lonejson_known_components jwt oidc curl openssl)
foreach(_lonejson_component IN LISTS lonejson_FIND_COMPONENTS)
  if(NOT _lonejson_component IN_LIST lonejson_known_components)
    set(lonejson_\${_lonejson_component}_FOUND FALSE)
    if(lonejson_FIND_REQUIRED_\${_lonejson_component})
      set(lonejson_FOUND FALSE)
    endif()
  endif()
endforeach()
unset(_lonejson_component)
unset(lonejson_known_components)
unset(_lonejson_prefix)
")

include(CMakePackageConfigHelpers)
set(cmake_version_file "${package_root}/lib/cmake/lonejson/lonejsonConfigVersion.cmake")
write_basic_package_version_file("${cmake_version_file}"
  VERSION "${LONEJSON_VERSION}"
  COMPATIBILITY AnyNewerVersion)

file(READ "${cmake_version_file}" cmake_standard_version_check)
file(WRITE "${cmake_version_file}"
"if(PACKAGE_FIND_VERSION_COUNT GREATER 0 AND
    PACKAGE_FIND_VERSION VERSION_LESS \"${abi_first_release}\")
  set(PACKAGE_VERSION \"${LONEJSON_VERSION}\")
  set(PACKAGE_VERSION_COMPATIBLE FALSE)
  return()
endif()

${cmake_standard_version_check}
# Match abbreviated exact requests such as 0.51 against 0.51.0.
if(PACKAGE_FIND_VERSION_COUNT GREATER 0 AND NOT PACKAGE_VERSION_UNSUITABLE AND
    NOT PACKAGE_FIND_VERSION_RANGE AND PACKAGE_FIND_VERSION VERSION_EQUAL PACKAGE_VERSION)
  set(PACKAGE_VERSION_EXACT TRUE)
endif()
")

include("${LONEJSON_ROOT}/cmake/lonejson_dist_dir.cmake")
lonejson_prepare_dist_dir()
set(archive_base "${package_stage_root}/${archive_name}.tar")
set(archive "${LONEJSON_DIST_DIR}/${archive_name}.tar.gz")

execute_process(
  COMMAND "${LONEJSON_ROOT}/scripts/archive_release_tree.sh"
    "${package_root}" "${archive_base}.gz"
  RESULT_VARIABLE tar_result
)
if(NOT tar_result EQUAL 0)
  message(FATAL_ERROR "failed to create package tar archive")
endif()

lonejson_publish_artifact("${archive_base}.gz" "${archive}")
