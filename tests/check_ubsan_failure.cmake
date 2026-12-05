execute_process(COMMAND "${PROBE}" RESULT_VARIABLE status ERROR_VARIABLE diagnostics)
if(status STREQUAL "0" OR NOT diagnostics MATCHES "runtime error: signed integer overflow")
  message(FATAL_ERROR "UBSan did not fail the process on signed overflow (${status}):\n${diagnostics}")
endif()
