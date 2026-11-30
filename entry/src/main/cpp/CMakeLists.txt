# CMakeLists for MuPDF NAPI bridge (HarmonyOS / OpenHarmony)
cmake_minimum_required(VERSION 3.5.0)
project(mupdf_harmony_napi)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(DEFINED PACKAGE_FIND_FILE)
  include(${PACKAGE_FIND_FILE})
endif()

include_directories(${NATIVERENDER_ROOT_PATH})
include_directories(${NATIVERENDER_ROOT_PATH}/include)

add_compile_definitions(LOG_DOMAIN=0x3200)
add_compile_definitions(LOG_TAG="MuPdfNapi")

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# ---- 预编译的 MuPDF 静态库（由 scripts/build-mupdf-ohos.sh 生成）----
set(MUPDF_PREBUILT_DIR ${NATIVERENDER_ROOT_PATH}/third_party/mupdf)
set(MUPDF_INCLUDE_DIR ${MUPDF_PREBUILT_DIR}/include)
set(MUPDF_LIB_DIR ${MUPDF_PREBUILT_DIR}/lib)

include_directories(${MUPDF_INCLUDE_DIR})

add_library(mupdf STATIC IMPORTED)
set_target_properties(mupdf PROPERTIES
  IMPORTED_LOCATION ${MUPDF_LIB_DIR}/libmupdf.a)

add_library(mupdf_third STATIC IMPORTED)
set_target_properties(mupdf_third PROPERTIES
  IMPORTED_LOCATION ${MUPDF_LIB_DIR}/libmupdf-third.a)

# ---- NAPI 桥接动态库 ----
add_library(mupdfnapi SHARED
  napi_init.cpp
  mupdf_bridge.cpp)

target_link_libraries(mupdfnapi PUBLIC
  mupdf
  mupdf_third
  libace_napi.z.so
  libhilog_ndk.z.so
  m)
