#!/usr/bin/env bash
# =============================================================================
# 用 HarmonyOS NDK 交叉编译 MuPDF 核心库 -> libmupdf.a / libmupdf-third.a
#
# MuPDF 源码来自本工程的 git submodule：third_party/mupdf
#   (git@github.com:ArtifexSoftware/mupdf.git)
# 若尚未初始化，请先执行：git submodule update --init --recursive
#
# 产物写入 entry/src/main/cpp/third_party/mupdf/{include,lib}
# 供 DevEco Studio 工程的 CMakeLists.txt 以 IMPORTED 静态库方式链接。
#
# 用法（在 Git Bash / MSYS2 / Linux / macOS 下执行）：
#   export OHOS_NDK_HOME="/d/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native"
#   bash scripts/build-mupdf-ohos.sh
# =============================================================================
set -euo pipefail

# ---------- 路径配置（可用环境变量覆盖）----------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# 默认使用工程内的 git submodule 作为 MuPDF 源码；可用环境变量覆盖
MUPDF_SRC="${MUPDF_SRC:-${PROJECT_ROOT}/third_party/mupdf}"
OUT_DIR="${OUT_DIR:-${PROJECT_ROOT}/entry/src/main/cpp/third_party/mupdf}"
# 中间产物放在工程 build/ 下，避免污染 submodule 工作树
OUT_BUILD="${OUT_BUILD:-${PROJECT_ROOT}/build/mupdf-ohos-arm64}"

# HarmonyOS NDK（DevEco Studio 自带）：目录应包含 llvm/bin 与 sysroot
# 未设置时自动探测常见安装位置
OHOS_NDK_HOME="${OHOS_NDK_HOME:-}"
if [[ -z "${OHOS_NDK_HOME}" ]]; then
  for candidate in \
    "/d/ohos-ndk" \
    "/d/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native" \
    "/c/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native" \
    "${HOME}/DevEco Studio/sdk/default/openharmony/native" \
    "/opt/ohos-sdk/native"; do
    if [[ -d "${candidate}/llvm/bin" && -d "${candidate}/sysroot" ]]; then
      OHOS_NDK_HOME="${candidate}"
      echo "[INFO] 自动探测到 NDK: ${OHOS_NDK_HOME}"
      break
    fi
  done
fi

if [[ -z "${OHOS_NDK_HOME}" ]]; then
  echo "[ERROR] 请先设置 OHOS_NDK_HOME，指向 HarmonyOS NDK 的 native 目录。" >&2
  echo "        例如：export OHOS_NDK_HOME='/d/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native'" >&2
  exit 1
fi

if [[ ! -d "${MUPDF_SRC}/source/fitz" ]]; then
  echo "[ERROR] 找不到 MuPDF 源码目录：${MUPDF_SRC}" >&2
  echo "        MuPDF 以 git submodule 引入，请先初始化：" >&2
  echo "          cd \"${PROJECT_ROOT}\" && git submodule update --init --recursive" >&2
  echo "        或用 MUPDF_SRC 环境变量指向其它 MuPDF 仓库根目录。" >&2
  exit 1
fi

# 校验 MuPDF 第三方子模块是否已 checkout（编译 PDF 必需 zlib/freetype/jbig2dec/openjpeg/mujs 等）
# 注意：MuPDF 直接编译第三方源码，不依赖它们各自的构建系统，故以是否有 .c 源文件判断
MISSING_SUBMODULES=""
for dep in zlib freetype jbig2dec openjpeg libjpeg mujs; do
  # freetype/openjpeg 的源码在子目录（如 src/、base/），需递归查找
  if ! find "${MUPDF_SRC}/thirdparty/${dep}" -name '*.c' -print -quit 2>/dev/null | grep -q .; then
    MISSING_SUBMODULES="${MISSING_SUBMODULES} ${dep}"
  fi
done
if [[ -n "${MISSING_SUBMODULES}" ]]; then
  echo "[ERROR] MuPDF 的第三方子模块未完整初始化，缺失：${MISSING_SUBMODULES}" >&2
  echo "        请执行：cd \"${MUPDF_SRC}\" && git submodule update --init --recursive" >&2
  exit 1
fi

# ---------- 工具链 ----------
CLANG="${OHOS_NDK_HOME}/llvm/bin/clang"
CLANGXX="${OHOS_NDK_HOME}/llvm/bin/clang++"
AR="${OHOS_NDK_HOME}/llvm/bin/llvm-ar"
RANLIB="${OHOS_NDK_HOME}/llvm/bin/llvm-ranlib"
SYSROOT="${OHOS_NDK_HOME}/sysroot"

# 自动探测 GNU make（Windows 下 DevEco 环境通常不带 make，MinGW 提供）
if ! command -v make >/dev/null 2>&1; then
  for m in \
    "/d/bin/mingw-w64/mingw-w32-18.0-ok/MinGW/bin" \
    "/c/MinGW/bin" \
    "/d/msys64/mingw64/bin" \
    "/usr/bin"; do
    if [[ -x "${m}/make" ]]; then
      export PATH="${m}:${PATH}"
      echo "[INFO] 使用 make: ${m}/make"
      break
    fi
  done
fi

for tool in "${CLANG}" "${CLANGXX}" "${AR}" "${SYSROOT}"; do
  if [[ ! -e "${tool}" ]]; then
    echo "[ERROR] NDK 工具链缺失：${tool}" >&2
    exit 1
  fi
done

TARGET="aarch64-linux-ohos"

# ---------- MuPDF 精简特性开关 ----------
# 目标：PDF 打开 + 渲染所需的最小依赖，去掉 JS / HTML / XPS / SVG / 条码 / JPX / ICC
# 字体：只保留 base14（urw），用已生成的 generated/*.c，避开 objcopy
FEATURE_FLAGS="\
  -DFZ_ENABLE_JS=0 \
  -DFZ_ENABLE_BROTLI=0 \
  -DFZ_ENABLE_HYPHEN=0 \
  -DFZ_ENABLE_XPS=0 \
  -DFZ_ENABLE_SVG=0 \
  -DFZ_ENABLE_CBZ=0 \
  -DFZ_ENABLE_HTML=0 \
  -DFZ_ENABLE_HTML_ENGINE=0 \
  -DFZ_ENABLE_EPUB=0 \
  -DFZ_ENABLE_FB=0 \
  -DFZ_ENABLE_MOBI=0 \
  -DFZ_ENABLE_OFFICE=0 \
  -DFZ_ENABLE_MD=0 \
  -DFZ_ENABLE_TXT=0 \
  -DFZ_ENABLE_DOCX_OUTPUT=0 \
  -DFZ_ENABLE_ODT_OUTPUT=0 \
  -DFZ_ENABLE_BARCODE=0 \
  -DFZ_ENABLE_JPX=0 \
  -DFZ_ENABLE_ICC=0"

FONT_FLAGS="\
  -DTOFU \
  -DTOFU_CJK \
  -DTOFU_CJK_EXT \
  -DTOFU_CJK_LANG \
  -DTOFU_NOTO \
  -DTOFU_SIL"

BASE_FLAGS="\
  -fPIC \
  -DAA_BITS=8 \
  -D_FILE_OFFSET_BITS=32 \
  ${FEATURE_FLAGS} \
  ${FONT_FLAGS}"

XCFLAGS="--target=${TARGET} --sysroot=${SYSROOT} ${BASE_FLAGS}"
XLDFLAGS="--target=${TARGET} --sysroot=${SYSROOT} -fPIC"

echo "============================================================"
echo " MuPDF HarmonyOS 交叉编译"
echo " 源码:   ${MUPDF_SRC}"
echo " NDK:    ${OHOS_NDK_HOME}"
echo " 目标:   ${TARGET}"
echo " 输出:   ${OUT_BUILD}"
echo "============================================================"

# 若 NDK 路径含空格，GNU make 的 $(CC) 拼接会被 shell 截断；
# 自动创建一个无空格的 junction（Windows）供编译使用。
NDK_FOR_MAKE="${OHOS_NDK_HOME}"
if [[ "${OHOS_NDK_HOME}" == *" "* ]]; then
  SHORT_NDK="/d/ohos-ndk"
  if [[ ! -d "${SHORT_NDK}/llvm/bin" ]]; then
    echo "[INFO] NDK 路径含空格，创建 junction: ${SHORT_NDK} -> ${OHOS_NDK_HOME}"
    cmd.exe /c mklink /J "D:\\ohos-ndk" "$(cygpath -w "${OHOS_NDK_HOME}")" >/dev/null 2>&1 || true
  fi
  if [[ -d "${SHORT_NDK}/llvm/bin" ]]; then
    NDK_FOR_MAKE="${SHORT_NDK}"
    echo "[INFO] 编译使用无空格路径: ${NDK_FOR_MAKE}"
  else
    echo "[WARN] 无法创建无空格 junction，含空格路径可能导致编译失败。" >&2
  fi
fi

CLANG="${NDK_FOR_MAKE}/llvm/bin/clang"
CLANGXX="${NDK_FOR_MAKE}/llvm/bin/clang++"
AR="${NDK_FOR_MAKE}/llvm/bin/llvm-ar"
RANLIB="${NDK_FOR_MAKE}/llvm/bin/llvm-ranlib"
SYSROOT="${NDK_FOR_MAKE}/sysroot"
XCFLAGS="--target=${TARGET} --sysroot=${SYSROOT} ${BASE_FLAGS}"
XLDFLAGS="--target=${TARGET} --sysroot=${SYSROOT} -fPIC"

cd "${MUPDF_SRC}"

# 关键：HAVE_OBJCOPY=no -> 使用 generated/*.c 字体，避免 lld 不支持 -b binary
#       threading=no     -> 单线程 core（本工程 NAPI 层已用 mutex 串行化）
#       USE_SYSTEM_*=no  -> 全部使用 thirdparty 内置源码
# 用一个恒返回失败的 pkg-config 替代，避免 Makefile 探测系统库（交叉编译也不需要）
PKG_CONFIG_STUB="${OUT_BUILD}/pkg-config-stub.sh"
mkdir -p "${OUT_BUILD}"
printf '#!/bin/sh\nexit 1\n' > "${PKG_CONFIG_STUB}"
chmod +x "${PKG_CONFIG_STUB}"

make libs \
  OS=Linux \
  build=release \
  OUT="${OUT_BUILD}" \
  CC="${CLANG}" \
  CXX="${CLANGXX}" \
  AR="${AR}" \
  RANLIB="${RANLIB}" \
  LD="${CLANG}" \
  PKG_CONFIG="${PKG_CONFIG_STUB}" \
  HAVE_OBJCOPY=no \
  HAVE_PTHREAD=no \
  threading=no \
  XCFLAGS="${XCFLAGS}" \
  XLDFLAGS="${XLDFLAGS}" \
  USE_SYSTEM_LIBS=no \
  USE_SYSTEM_FREETYPE=no \
  USE_SYSTEM_JBIG2DEC=no \
  USE_SYSTEM_LIBJPEG=no \
  USE_SYSTEM_OPENJPEG=no \
  USE_SYSTEM_ZLIB=no \
  USE_SYSTEM_LCMS2=no \
  USE_SYSTEM_MUJS=no \
  USE_SYSTEM_GUMBO=no \
  USE_SYSTEM_HARFBUZZ=no \
  USE_SYSTEM_BROTLI=no \
  USE_SYSTEM_CMARK_GFM=no \
  brotli=no \
  mujs=no \
  html=no \
  xps=no \
  svg=no \
  extract=no \
  barcode=no \
  tofu=yes \
  tofu_cjk=yes \
  -j"$(nproc 2>/dev/null || echo 4)"

# ---------- 拷贝产物到工程 ----------
mkdir -p "${OUT_DIR}/lib" "${OUT_DIR}/include"

if [[ ! -f "${OUT_BUILD}/libmupdf.a" ]]; then
  echo "[ERROR] 未找到 ${OUT_BUILD}/libmupdf.a，编译可能失败。" >&2
  exit 1
fi

cp -f "${OUT_BUILD}/libmupdf.a" "${OUT_DIR}/lib/libmupdf.a"
echo "[OK] libmupdf.a -> ${OUT_DIR}/lib/"

if [[ -f "${OUT_BUILD}/libmupdf-third.a" ]]; then
  cp -f "${OUT_BUILD}/libmupdf-third.a" "${OUT_DIR}/lib/libmupdf-third.a"
  echo "[OK] libmupdf-third.a -> ${OUT_DIR}/lib/"
else
  # 某些精简配置下 third 为空，创建一个空归档保证 CMake 链接不断链
  "${AR}" crs "${OUT_DIR}/lib/libmupdf-third.a"
  echo "[OK] 生成空的 libmupdf-third.a（无需第三方库）"
fi

# 拷贝头文件（保留目录结构）
rm -rf "${OUT_DIR}/include/mupdf"
cp -R "${MUPDF_SRC}/include/mupdf" "${OUT_DIR}/include/"
echo "[OK] headers -> ${OUT_DIR}/include/mupdf"

echo ""
echo "[DONE] MuPDF 交叉编译完成。现在用 DevEco Studio 打开工程即可编译 APP。"
