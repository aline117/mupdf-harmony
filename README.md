# MuPDF 阅读器 for HarmonyOS 7（API 26）

基于 [MuPDF](https://mupdf.readthedocs.io/) 的 PDF 阅读器鸿蒙原生工程。第一版实现最小可读能力：**打开本地 PDF → 渲染页面 → 翻页 → 缩放**。

- 目标平台：HarmonyOS 7 / API 26（语义化版本 26.0.0），纯血鸿蒙，仅原生 HAP
- 技术方案：MuPDF C 源码由 **DevEco 的 CMake 直接编译**（随 HAP 构建一次完成）→ NAPI 桥接（`libmupdfnapi.so`）→ ArkTS/ArkUI
- MuPDF 源码：git submodule `git@github.com:ArtifexSoftware/mupdf.git`（锁定 commit `bee1d0937`），位于 `third_party/mupdf`

---

## 一、功能

| 能力 | 状态 |
| --- | --- |
| 通过系统文件选择器打开本地 PDF | ✅ |
| 页面渲染（RGBA8888 → PixelMap） | ✅ |
| 上一页 / 下一页 | ✅ |
| 缩放（50% ~ 200%，步长 5%） | ✅ |
| 页码显示（滚动跟随）、点页码弹「跳页」输入跳转 | ✅ |
| 单页 / 适合宽度连续页面模式 | ✅ |
| 工具栏「⋯」更多菜单（打开、跳页、预设缩放、关于） | ✅ |
| 目录 / 文本搜索 / 文本选择 / 注释 | ❌ 后续版本 |

### 工具栏（默认显示在底部）

底部工具栏从左到右为：

`当前页码 / 总页数`　`←`　`→`　`阅读模式`　`−`　`百分比`　`＋`　`⋯`

- 左下角显示当前页码（纯 `Text`，随滚动实时刷新）；点击它或从「⋯」菜单选「跳页」会弹出「跳页」输入框，输入页码回车或点「跳转」即可跳转。
- `←` / `→`：上一页 / 下一页。
- 阅读模式：默认 **适合宽度连续页面**（`▤`），可切换到单页（`▢`）；连续模式滚动时页码跟随可见页变化，并按需加载相邻页，最多驻留 12 页以控制内存。
- `−` / `＋`：按 5% 步长缩放，范围 50% ~ 200%；默认 100%。
- `⋯` 更多菜单：打开 PDF、跳页（按页码跳转）、切换阅读模式、适合宽度 100%、50%、200%、关于。
- 翻页、阅读模式、缩放和更多按钮使用 `resources/base/media/ic_*.svg` 矢量图标，不是文字字符。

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
│       │   ├── pages/Index.ets        # 主页面（工具栏/翻页/阅读模式/缩放 UI）
│       │   └── common/MuPdfApi.ets    # NAPI 封装 + PixelMap 转换
│       ├── cpp/
│       │   ├── napi_init.cpp          # NAPI 模块注册与函数导出
│       │   ├── mupdf_bridge.h/.cpp    # MuPDF 引擎封装（句柄式多文档管理）
│       │   ├── CMakeLists.txt         # 直接编译 submodule 中的 MuPDF 源码
│       │   └── types/libmupdfnapi/    # NAPI 类型声明（oh-package 本地依赖）
│       ├── resources/                 # 字符串/颜色/图标/页面配置
│       └── module.json5               # 模块配置（API 26）
├── third_party/mupdf/                 # MuPDF git submodule（源码，只读）
├── scripts/
│   └── build-mupdf-ohos.sh            # 独立交叉编译脚本（备用，见 §5）
├── build-profile.json5                # 工程配置（compatibleSdkVersion 26）
├── hvigorfile.ts / oh-package.json5
└── hvigor/hvigor-config.json5
```

---

## 三、构建步骤

### 前置条件

1. 安装 **DevEco Studio 26.0.0 Release（26.0.0.821 或更高）**，安装时勾选 **HarmonyOS SDK 26.0.0（API 26）** 与 **Native（NDK）** 组件。NDK 需含 CMake 3.28+ / Ninja / clang 15。
2. 本机已验证环境（2026-12-01）：
   - IDE：`D:\Program Files\Huawei\DevEco Studio`
   - NDK：`D:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\native`
   - NDK clang 15.0.4；CMake 3.28.2；hvigor 6.26.9；Node 22

### 步骤 1：克隆工程（含 MuPDF 子模块）

```bash
git clone --recurse-submodules git@github.com:aline117/mupdf-harmony.git
cd mupdf-harmony
```

若已克隆但子模块为空：

```bash
git submodule update --init --recursive
```

> MuPDF 源码由 submodule 管理，DevEco 构建时会由 CMake **直接从源码编译**，无需任何预编译步骤。`third_party/mupdf` 缺失会导致 CMake 配置阶段报错提示。

### 步骤 2：编译 HAP（CMake 自动编译 MuPDF 源码）

**方式 A（DevEco Studio GUI，推荐）**：打开工程 → 配置签名 → 连接真机/模拟器（API 26）→ Run。

**方式 B（命令行，已实测通过）**：

```bash
cd /f/git/mupdf-harmony
export DEVECO_SDK_HOME="D:/Program Files/Huawei/DevEco Studio/sdk"
export OHOS_SDK_HOME="$DEVECO_SDK_HOME"
node "D:/Program Files/Huawei/DevEco Studio/tools/hvigor/bin/hvigorw.js" \
  assembleHap --mode module -p module=entry@default -p product=default --parallel
```

实测结果（2026-12-01）：**BUILD SUCCESSFUL，33/33 tasks 通过，约 37 秒**，CMake 从源码为每种 ABI 编译约 270 个 C 文件，产物：
```
entry/build/default/outputs/default/entry-default-unsigned.hap   (15 MB)
  ├─ libs/arm64-v8a/libmupdfnapi.so  (6.05 MB, 已 strip，内含 MuPDF)
  ├─ libs/arm64-v8a/libc++_shared.so
  ├─ libs/x86_64/libmupdfnapi.so     (5.82 MB, 已 strip，内含 MuPDF)
  └─ libs/x86_64/libc++_shared.so
```
> 模拟器为 x86_64，若只配 `arm64-v8a` 会报 `install parse native so failed`（错误码 9568347）。两种 ABI 都配置即可同时支持真机与模拟器。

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

`renderPage` 的 `zoom` 为 MuPDF 缩放系数（1.0 ≈ 72dpi）；ArkUI 层百分比直接对应 `zoom`（100% = 1.0），无额外倍率系数，每次点 `+`/`−` 变化 5%。

---

## 五、注意事项与已知限制

- **CPU 架构**：同时构建 `arm64-v8a`（真机）与 `x86_64`（模拟器），配置在 `entry/build-profile.json5` 的 `abiFilters`。CMake 会用 OHOS NDK toolchain 为每种架构分别编译全部 MuPDF 源码。两种 ABI 的 HAP 约 22MB（含 CJK 字体）。
- **渲染线程**：第一版为同步渲染，大页面在低端机上可能有短暂卡顿；`MuPdfEngine` 已用 mutex 串行化，多线程安全。后续可改为 `napi_create_async_work` 异步渲染。
- **字体（中文/日文/韩文）**：CMake 启用了 `TOFU` + `TOFU_CJK_EXT` + `TOFU_NOTO` + `TOFU_SIL` 宏——保留 base14（urw）+ **CJK 字体 DroidSansFallback**，裁剪 SIL/NOTO 以控制体积。CJK 字体由 `scripts/gen-cjk-font.sh` 从 submodule 的 `resources/fonts/droid/DroidSansFallback.ttf` 生成，产物 `entry/src/main/cpp/generated_fonts/DroidSansFallback.ttf.c`（约 15MB）随工程提交、CMake 直接编译进 so。这样 PDF 中**未嵌入字体的中文**（如使用 STSong-Light 等标准 CJK 字体名的文档）也能正常显示，不再是豆腐块。⚠️ 关键：切勿定义 `TOFU_CJK`，它会跳过全部 CJK 字体导致中文无法显示。中文文件名的标题栏已通过 `decodeURIComponent` 正确解码 picker 返回的百分号编码 URI。
- **特性裁剪**：`CMakeLists.txt` 中关闭了 JS / HTML / XPS / SVG / CBZ / 条码 / JPX / ICC 等，只保留 PDF + 内置图片解码；第三方库仅编译 zlib / freetype / jbig2dec / libjpeg（源文件用官方 `Makelists` 的精确清单，避免 glob 引入工具程序）。
- **缩放与像素缓冲**：NAPI 层用 `napi_create_external_arraybuffer`（native `malloc` + GC 回调释放）零拷贝包装渲染结果。⚠️ 切勿改回 `napi_create_buffer_copy`/`napi_create_arraybuffer`——实测本机 OHOS NDK 上这两个 API 创建 ≥2MB 缓冲区会失败（status=1），导致放大后（100%+）页面空白；external arraybuffer 实测 7.7MB 仍正常。
- **连续滚动**：`Scroll` 内的每页 `Image` 必须按页面像素宽高比设置外层 `Column` 的 `.aspectRatio(view.width / view.height)`（页面尺寸由 `pixelMap.getImageInfoSync()` 读取并存进 `PageView`）。⚠️ 若只给 `Image` 设 `width('100%')` 而不撑开高度，`Scroll` 内容高度会塌陷、滚动范围趋近于 0，表现为"滚动时页面不动"且频繁误触发 `onReachEnd`。
- **滚动页码跟随**：⚠️ 三个易踩的坑——(1) 页码显示必须用纯 `Text` 绑定 `@State pageIndex`，若用 `TextInput({ text: ... })`，其 `text` 参数不保证随 `@State` 刷新（用户手动输入后由组件内部文本状态接管），会出现"内部页码已更新、界面数字不动"；(2) `onScroll` 已废弃且其回调参数是「每帧偏移量」而非绝对位置，改用 `onDidScroll` 作为触发信号，绝对偏移统一由 `Scroller.currentOffset().yOffset` 读取；(3) 连续模式是「滑动窗口」，页码计算只能累加当前 `pageViews` 窗口内各页的显示高度，不能从全局第 0 页累加（窗口 shift 后坐标系会错乱）。每页高度由 `onAreaChange` 实测、未布局时用像素宽高比估算兜底。`onReachEnd` 追加下一页、顶部 `onDidScroll` 加载上一页。
- **权限**：通过 `DocumentViewPicker` 选择文件获得临时授权，无需申请存储静态权限。
- **独立交叉编译脚本**：`scripts/build-mupdf-ohos.sh` 保留用于脱离 DevEco 单独产出 `.a`（备用）；HAP 构建不依赖它。它仍默认从 submodule 读取源码（可用 `MUPDF_SRC` 覆盖）。
- **许可**：MuPDF 使用 AGPL-3.0；商用需向 Artifex 获取商业授权（见 `third_party/mupdf/COPYING`）。

---

## 六、待办（后续版本）

- [ ] 目录 / 书签跳转
- [ ] 文本选择、复制、搜索
- [ ] 异步渲染（`napi_create_async_work`）+ 页面预取
- [ ] 手势缩放 / 拖动平移
- [ ] 连续滚动模式完善（精确滚动定位、全文连续加载）
- [ ] 暗色模式
