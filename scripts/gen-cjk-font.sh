#!/bin/bash
# 生成 CJK 字体（DroidSansFallback）的 C 数组源文件。
#
# MuPDF 官方 Makefile 在 HAVE_OBJCOPY=no 时用 scripts/hexdump.sh 把字体
# 转成 C 数组。本工程不依赖 submodule 的 generated/ 目录（避免污染子模块），
# 因此把产物固定放到 entry/src/main/cpp/generated_fonts/ 并随工程提交。
#
# 用法（Git Bash / Linux / macOS）：
#   bash scripts/gen-cjk-font.sh
#
# 源文件：third_party/mupdf/resources/fonts/droid/DroidSansFallback.ttf

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MUPDF_ROOT="${PROJECT_ROOT}/third_party/mupdf"
TTF="${MUPDF_ROOT}/resources/fonts/droid/DroidSansFallback.ttf"
HEXDUMP="${MUPDF_ROOT}/scripts/hexdump.sh"
OUT_DIR="${PROJECT_ROOT}/entry/src/main/cpp/generated_fonts"
OUT="${OUT_DIR}/DroidSansFallback.ttf.c"

if [[ ! -f "${TTF}" ]]; then
  echo "[ERROR] 找不到 CJK 字体源文件：${TTF}" >&2
  echo "        请先初始化 submodule：git submodule update --init --recursive" >&2
  exit 1
fi

if [[ ! -f "${HEXDUMP}" ]]; then
  echo "[ERROR] 找不到 MuPDF hexdump 脚本：${HEXDUMP}" >&2
  exit 1
fi

mkdir -p "${OUT_DIR}"
echo "[INFO] 生成 CJK 字体 C 数组：${TTF} -> ${OUT}"
bash "${HEXDUMP}" "${TTF}" > "${OUT}"
echo "[INFO] 完成，大小：$(du -h "${OUT}" | cut -f1)"
echo "[INFO] 符号：_binary_DroidSansFallback_ttf / _binary_DroidSansFallback_ttf_size"
