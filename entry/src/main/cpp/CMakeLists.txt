# CMakeLists for MuPDF NAPI bridge (HarmonyOS / OpenHarmony)
# MuPDF 源码直接来自工程 git submodule：third_party/mupdf
# DevEco 构建 HAP 时由本文件直接从源码编译，无需预先交叉编译出 .a
cmake_minimum_required(VERSION 3.12.0)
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

# ============================================================================
# MuPDF submodule 源码根目录
# entry/src/main/cpp -> entry/src/main -> entry/src -> entry -> 工程根
# ============================================================================
get_filename_component(MUPDF_ROOT
  "${NATIVERENDER_ROOT_PATH}/../../../../third_party/mupdf" ABSOLUTE)

if(NOT EXISTS "${MUPDF_ROOT}/source/fitz/context.c")
  message(FATAL_ERROR
    "找不到 MuPDF 源码：${MUPDF_ROOT}\n"
    "请先初始化子模块：git submodule update --init --recursive")
endif()

# ----------------------------------------------------------------------------
# 特性裁剪宏：只保留 PDF + 内置 base14 字体 + JPEG/PNG 图片。
# 与 scripts/build-mupdf-ohos.sh 中已在本机验证通过的开关保持一致。
# 注意 FZ_ENABLE_HTML/EPUB/MOBI/FB2/TXT/OFFICE/MD 必须全为 0，
# 否则 config.h 会因 FZ_ENABLE_HTML_ENGINE=0 触发 #error。
# 字体宏：保留 base14（urw）+ CJK（DroidSansFallback），裁剪 SIL/NOTO。
# 关键：定义 TOFU_CJK 会跳过全部 CJK 字体导致中文显示成豆腐块，切勿定义。
# TOFU_CJK_EXT 表示使用 DroidSansFallback.ttf（已生成为 generated_fonts/DroidSansFallback.ttf.c）。
# ----------------------------------------------------------------------------
add_compile_definitions(
  FZ_ENABLE_JS=0
  FZ_ENABLE_BROTLI=0
  FZ_ENABLE_HYPHEN=0
  FZ_ENABLE_XPS=0
  FZ_ENABLE_SVG=0
  FZ_ENABLE_CBZ=0
  FZ_ENABLE_IMG=0
  FZ_ENABLE_HTML=0
  FZ_ENABLE_HTML_ENGINE=0
  FZ_ENABLE_EPUB=0
  FZ_ENABLE_FB2=0
  FZ_ENABLE_MOBI=0
  FZ_ENABLE_OFFICE=0
  FZ_ENABLE_MD=0
  FZ_ENABLE_TXT=0
  FZ_ENABLE_DOCX_OUTPUT=0
  FZ_ENABLE_ODT_OUTPUT=0
  FZ_ENABLE_BARCODE=0
  FZ_ENABLE_JPX=0
  FZ_ENABLE_ICC=0
  TOFU
  TOFU_CJK_EXT
  TOFU_NOTO
  TOFU_SIL
  AA_BITS=8
  NDEBUG
)

# ============================================================================
# 第三方库（target 各自带 include 路径与编译宏，避免相互污染）
# FZ_ENABLE_JS/JPX/ICC/BROTLI 均为 0，故不需要 mujs/openjpeg/lcms2/brotli
# ============================================================================

# ---- zlib（官方 Makelists 精确 10 个，勿用 glob——会带入 example/minigzip 等工具）----
set(ZLIB_SRC
  adler32.c compress.c crc32.c deflate.c inffast.c
  inflate.c inftrees.c trees.c uncompr.c zutil.c)
list(TRANSFORM ZLIB_SRC PREPEND "${MUPDF_ROOT}/thirdparty/zlib/")
add_library(mupdf_zlib STATIC ${ZLIB_SRC})
target_include_directories(mupdf_zlib PUBLIC ${MUPDF_ROOT}/thirdparty/zlib)
target_compile_definitions(mupdf_zlib PRIVATE HAVE_UNISTD_H HAVE_STDARG_H)

# ---- freetype（官方 Makelists 精确 22 个；glob src/base/*.c 会抓进 ftadvanc 等导致重复符号）----
set(FREETYPE_SRC
  base/ftbase.c base/ftbbox.c base/ftbitmap.c base/ftdebug.c
  base/ftfstype.c base/ftgasp.c base/ftglyph.c base/ftinit.c
  base/ftstroke.c base/ftsynth.c base/ftsystem.c base/fttype1.c
  cff/cff.c cid/type1cid.c psaux/psaux.c pshinter/pshinter.c
  psnames/psnames.c raster/raster.c sfnt/sfnt.c smooth/smooth.c
  truetype/truetype.c type1/type1.c)
list(TRANSFORM FREETYPE_SRC PREPEND "${MUPDF_ROOT}/thirdparty/freetype/src/")
add_library(mupdf_freetype STATIC ${FREETYPE_SRC})
target_include_directories(mupdf_freetype PUBLIC
  ${MUPDF_ROOT}/thirdparty/freetype/include
  ${MUPDF_ROOT}/scripts/freetype)
target_compile_definitions(mupdf_freetype PRIVATE
  FT2_BUILD_LIBRARY
  FT_CONFIG_MODULES_H=\"slimftmodules.h\"
  FT_CONFIG_OPTIONS_H=\"slimftoptions.h\")

# ---- jbig2dec ----
set(JBIG2DEC_SRC
  jbig2.c jbig2_arith.c jbig2_arith_iaid.c jbig2_arith_int.c
  jbig2_generic.c jbig2_halftone.c jbig2_huffman.c jbig2_hufftab.c
  jbig2_image.c jbig2_mmr.c jbig2_page.c jbig2_refinement.c
  jbig2_segment.c jbig2_symbol_dict.c jbig2_text.c)
list(TRANSFORM JBIG2DEC_SRC PREPEND "${MUPDF_ROOT}/thirdparty/jbig2dec/")
add_library(mupdf_jbig2dec STATIC ${JBIG2DEC_SRC})
target_include_directories(mupdf_jbig2dec PUBLIC
  ${MUPDF_ROOT}/thirdparty/jbig2dec
  ${MUPDF_ROOT}/include)
target_compile_definitions(mupdf_jbig2dec PRIVATE
  HAVE_STDINT_H
  JBIG_EXTERNAL_MEMENTO_H=\"mupdf/memento.h\")

# ---- libjpeg（官方 Makelists 精确 44 个；glob 会带入 cjpeg/djpeg/cdjpeg 等需要 io.h 的工具）----
set(LIBJPEG_SRC
  jaricom.c jcapimin.c jcapistd.c jcarith.c jccoefct.c jccolor.c jcdctmgr.c
  jchuff.c jcinit.c jcmainct.c jcmarker.c jcmaster.c jcomapi.c jcparam.c
  jcprepct.c jcsample.c jdapimin.c jdapistd.c jdarith.c jdatadst.c jdatasrc.c
  jdcoefct.c jdcolor.c jddctmgr.c jdhuff.c jdinput.c jdmainct.c jdmarker.c
  jdmaster.c jdmerge.c jdpostct.c jdsample.c jdtrans.c jerror.c jfdctflt.c
  jfdctfst.c jfdctint.c jidctflt.c jidctfst.c jidctint.c jmemmgr.c
  jquant1.c jquant2.c jutils.c)
list(TRANSFORM LIBJPEG_SRC PREPEND "${MUPDF_ROOT}/thirdparty/libjpeg/")
add_library(mupdf_jpeg STATIC ${LIBJPEG_SRC})
target_include_directories(mupdf_jpeg PUBLIC
  ${MUPDF_ROOT}/thirdparty/libjpeg
  ${MUPDF_ROOT}/scripts/libjpeg)

# ---- 汇总：libmupdf-third.a 等价物 ----
add_library(mupdf_third INTERFACE)
target_link_libraries(mupdf_third INTERFACE
  mupdf_zlib mupdf_freetype mupdf_jbig2dec mupdf_jpeg)

# ============================================================================
# MuPDF 核心：source/fitz/*.c + source/pdf/*.c + base14 字体资源
# 与官方 Makefile 的 wildcard 展开等价；其他格式（xps/svg/html/cbz）由宏裁剪
# ============================================================================
file(GLOB MUPDF_CORE_SRC
  ${MUPDF_ROOT}/source/fitz/*.c
  ${MUPDF_ROOT}/source/pdf/*.c)
file(GLOB MUPDF_FONT_SRC
  ${MUPDF_ROOT}/generated/resources/fonts/urw/*.cff.c)
# CJK 字体（简体/繁体中文、日文、韩文）：由 resources/fonts/droid/DroidSansFallback.ttf
# 经 scripts/hexdump.sh 生成的 C 数组，随工程存放，避免依赖 submodule 的 generated 目录。
set(MUPDF_CJK_FONT_SRC ${CMAKE_CURRENT_SOURCE_DIR}/generated_fonts/DroidSansFallback.ttf.c)
if(NOT EXISTS "${MUPDF_CJK_FONT_SRC}")
  message(FATAL_ERROR "找不到 CJK 字体资源：${MUPDF_CJK_FONT_SRC}，请运行 scripts/gen-cjk-font.sh 生成")
endif()
list(APPEND MUPDF_FONT_SRC ${MUPDF_CJK_FONT_SRC})

if(NOT MUPDF_FONT_SRC)
  message(FATAL_ERROR "找不到字体资源（base14 / CJK）")
endif()

add_library(mupdf STATIC ${MUPDF_CORE_SRC} ${MUPDF_FONT_SRC})
# 字体文件是巨大的 C 数组，降优化级别以加快编译
set_source_files_properties(${MUPDF_FONT_SRC} PROPERTIES COMPILE_FLAGS "-O0")
target_include_directories(mupdf PUBLIC ${MUPDF_ROOT}/include)
target_link_libraries(mupdf PUBLIC mupdf_third)

# ============================================================================
# NAPI 桥接动态库
# ============================================================================
add_library(mupdfnapi SHARED
  napi_init.cpp
  mupdf_bridge.cpp)

target_link_libraries(mupdfnapi PUBLIC
  mupdf
  libace_napi.z.so
  libhilog_ndk.z.so
  m)
