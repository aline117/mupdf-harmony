# MuPDF 阅读器 for HarmonyOS 7（API 26）

基于 [MuPDF](https://mupdf.readthedocs.io/) 的 PDF 阅读器鸿蒙原生工程。第一版实现最小可读能力：**打开本地 PDF → 渲染页面 → 翻页 → 缩放**。

- 目标平台：HarmonyOS 7 / API 26（语义化版本 26.0.0），纯血鸿蒙，仅原生 HAP
- 技术方案：MuPDF C 核心 → HarmonyOS NDK 交叉编译 → NAPI 桥接（`libmupdfnapi.so`）→ ArkTS/ArkUI
- MuPDF 源码：`F:\git\pdf.mupdf`（本工程不修改其任何源码，独立目录开发）

---

## 一、功能

| 能力 | 状态 |
| --- | --- |
| 通过系统文件选择器打开本地 PDF | ✅ |
| 页面渲染（RGBA8888 → PixelMap） | ✅ |
| 上一页 / 下一页 | ✅ |
| 缩放（50% ~ 400%） | ✅ |
| 页码显示 | ✅ |
| 目录 / 搜索 / 文本选择 / 注释 | ❌ 后续版本 |

---

## 二、目录结构

```
mupdf-harmony/
├── AppScope/                          # 应用级配置（包名、图标、名称）
│   └── app.json5
├── entry/                             # 主模块
│   └── src/main/
│       ├── ets/
│       │   ├── entryability/EntryAbility.ets
│       │   ├── pages/Index.ets        # 主页面（文件选择/翻页/缩放 UI）
│       │   └── common/MuPdfApi.ets    # NAPI 封装 + PixelMap 转换
│       ├── cpp/
│       │   ├── napi_init.cpp          # NAPI 模块注册与函数导出
│       │   ├── mupdf_bridge.h/.cpp    # MuPDF 引擎封装（句柄式多文档管理）
│       │   ├── CMakeLists.txt         # 链接预编译 libmupdf*.a
│       │   ├── types/libmupdfnapi/    # NAPI 类型声明（oh-package 本地依赖）
│       │   └── third_party/mupdf/     # 交叉编译产物（include + lib）
│       ├── resources/                 # 字符串/颜色/图标/页面配置
│       └── module.json5               # 模块配置（API 26）
├── scripts/
│   └── build-mupdf-ohos.sh            # MuPDF 交叉编译脚本
├── build-profile.json5                # 工程配置（compatibleSdkVersion 26）
├── hvigorfile.ts / oh-package.json5
└── hvigor/hvigor-config.json5
```

---

## 三、构建步骤

### 前置条件

1. 安装 **DevEco Studio 26.0.0 Release（26.0.0.821 或更高）**，安装时勾选 **HarmonyOS SDK 26.0.0（API 26）** 与 **Native（NDK）** 组件。
2. 本机已验证环境（2026-11-30）：
   - IDE：`D:\Program Files\Huawei\DevEco Studio`
   - SDK：`D:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\native`
   - NDK clang 15.0.4；CMake 3.28.2；hvigor 6.26.9；Node 22；GNU make 位于 `D:\bin\mingw-w64\...\MinGW\bin`
   - 已创建无空格 junction `D:\ohos-ndk` → NDK native 目录（规避 make 中带空格路径被截断）

### 步骤 1：交叉编译 MuPDF 核心库

在 **Git Bash** 中执行（脚本会自动探测 NDK 与 make）：

```bash
cd /f/git/mupdf-harmony
bash scripts/build-mupdf-ohos.sh
```

脚本会自动：探测 NDK 路径 → 创建无空格 junction → 用官方 Makefile + NDK clang 交叉编译 → 拷贝产物到工程。

成功后会生成：
```
entry/src/main/cpp/third_party/mupdf/lib/libmupdf.a       (6.36 MB, elf64-littleaarch64)
entry/src/main/cpp/third_party/mupdf/lib/libmupdf-third.a  (2.55 MB)
entry/src/main/cpp/third_party/mupdf/include/mupdf/...     (86 个头文件)
```

> 精简开关：关闭 JS / HTML / XPS / SVG / 条码 / JPX / ICC，仅保留 PDF + 内置 base14 字体；`HAVE_OBJCOPY=no` 规避 lld 对 `-b binary` 的兼容性问题；用 stub pkg-config 避免交叉编译时误探系统库。

### 步骤 2：编译 HAP

**方式 A（DevEco Studio GUI，推荐）**：打开工程 → 配置签名 → 连接真机/模拟器（API 26）→ Run。

**方式 B（命令行，已实测通过）**：

```bash
cd /f/git/mupdf-harmony
export DEVECO_SDK_HOME="D:/Program Files/Huawei/DevEco Studio/sdk"
export OHOS_SDK_HOME="$DEVECO_SDK_HOME"
node "D:/Program Files/Huawei/DevEco Studio/tools/hvigor/bin/hvigorw.js" \
  assembleHap --mode module -p module=entry@default -p product=default --parallel
```

实测结果：**BUILD SUCCESSFUL，33/33 tasks 通过**，产物：
```
entry/build/default/outputs/default/entry-default-unsigned.hap   (5.8 MB)
  └─ libs/arm64-v8a/libmupdfnapi.so  (4.7 MB, 已 strip)
  └─ libs/arm64-v8a/libc++_shared.so
```

> 命令行构建的是 **unsigned.hap**；如需安装到真机，请在 DevEco Studio 里配置签名后重新构建签名为 `entry-default-signed.hap`。

---

## 四、NAPI 接口

`libmupdfnapi.so` 导出（声明见 `entry/src/main/cpp/types/libmupdfnapi/index.d.ts`）：

| 函数 | 说明 | 返回 |
| --- | --- | --- |
| `openDocument(data: ArrayBuffer): number` | 用 PDF 字节打开文档 | 正整数句柄（异常时抛错） |
| `getPageCount(handle): number` | 页数 | 页数 |
| `renderPage(handle, pageIndex, zoom): RenderResult` | 渲染指定页 | `{ pixels: ArrayBuffer, width, height, stride }`（RGBA8888） |
| `closeDocument(handle): void` | 关闭单个文档 | — |
| `closeAll(): void` | 关闭全部文档 | — |

`renderPage` 的 `zoom` 为 MuPDF 缩放系数（1.0 ≈ 72dpi）；ArkUI 层用 `baseScale × 用户缩放` 换算。

---

## 五、注意事项与已知限制

- **CPU 架构**：目前只构建 `arm64-v8a`（当前鸿蒙主力机型）。如需 x86_64 模拟器，在 `build-profile.json5` 的 `abiFilters` 中补充，并用对应 target 重新交叉编译 MuPDF。
- **渲染线程**：第一版为同步渲染，大页面在低端机上可能有短暂卡顿；`MuPdfEngine` 已用 mutex 串行化，多线程安全。后续可改为 `napi_create_async_work` 异步渲染。
- **字体**：使用 base14 内置字体，含 CJK 回退标志；若 PDF 自带字体子集，显示正常。
- **权限**：通过 `DocumentViewPicker` 选择文件获得临时授权，无需申请存储静态权限。
- **许可**：MuPDF 使用 AGPL-3.0；商用需向 Artifex 获取商业授权（见 `F:\git\pdf.mupdf\COPYING`）。

---

## 六、待办（后续版本）

- [ ] 目录 / 书签跳转
- [ ] 文本选择、复制、搜索
- [ ] 异步渲染（`napi_create_async_work`）+ 页面预取
- [ ] 手势缩放 / 拖动平移
- [ ] 暗色模式、连续滚动模式
