cmake_minimum_required(VERSION 3.5.0)
project(nexte_gaze_ar)

# Native AR Engine face tracker for the gaze page turn feature: eyeball
# blendshape coefficients through the HMS AREngine C API human-perception
# session. The faceDetector camera pipeline stays the fallback path.
# The AREngine NDK library ships in the HMS sysroot, not the OpenHarmony
# one OHOS_SDK_NATIVE points at, so its root is derived and linked by path.
add_library(nexte_gaze_ar SHARED gaze_ar_tracker.cpp)
target_compile_features(nexte_gaze_ar PRIVATE cxx_std_17)
string(REPLACE "openharmony" "hms" NEXTE_HMS_NATIVE "${OHOS_SDK_NATIVE}")
if(OHOS_ARCH STREQUAL "arm64-v8a")
    set(NEXTE_HMS_LIBDIR "aarch64-linux-ohos")
else()
    set(NEXTE_HMS_LIBDIR "${OHOS_ARCH}-linux-ohos")
endif()
set(NEXTE_ARENGINE_LIB "${NEXTE_HMS_NATIVE}/sysroot/usr/lib/${NEXTE_HMS_LIBDIR}/libarengine_ndk.z.so")
if(NOT EXISTS "${NEXTE_ARENGINE_LIB}")
    message(FATAL_ERROR "HMS AREngine NDK library not found at ${NEXTE_ARENGINE_LIB}")
endif()
target_include_directories(nexte_gaze_ar PRIVATE "${NEXTE_HMS_NATIVE}/sysroot/usr/include")
target_link_libraries(nexte_gaze_ar PRIVATE libace_napi.z.so "${NEXTE_ARENGINE_LIB}")
