#include "mupdf_bridge.h"

#include <hilog/log.h>
#include <napi/native_api.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x3200
#define LOG_TAG "MuPdfNapi"

namespace {

using mupdf_harmony::MuPdfEngine;
using mupdf_harmony::RenderedPage;

// external arraybuffer 的释放回调：NAPI/JS 侧不再持有该 buffer 时由 GC 调用
void freePixelBuffer(napi_env /*env*/, void *data, void * /*hint*/) {
    std::free(data);
}

// 抛出一个 Error，携带 message
napi_value throwError(napi_env env, const char *message) {
    bool pending = false;
    napi_is_exception_pending(env, &pending);
    if (!pending) {
        napi_throw_error(env, nullptr, message ? message : "unknown error");
    }
    return nullptr;
}

// 从 napi_value 读取 int32；失败返回默认值并抛错
bool getInt32(napi_env env, napi_value value, int32_t *out) {
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, value, &type) != napi_ok || type != napi_number) {
        throwError(env, "参数必须为数字");
        return false;
    }
    if (napi_get_value_int32(env, value, out) != napi_ok) {
        throwError(env, "无法读取数字参数");
        return false;
    }
    return true;
}

// openDocument(data: ArrayBuffer): number  返回文档句柄
napi_value OpenDocument(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 1) {
        return throwError(env, "openDocument 需要 1 个 ArrayBuffer 参数");
    }

    void *data = nullptr;
    size_t len = 0;
    if (napi_get_arraybuffer_info(env, args[0], &data, &len) != napi_ok) {
        return throwError(env, "参数不是有效的 ArrayBuffer");
    }

    int pageCount = 0;
    std::string error;
    int handle = MuPdfEngine::instance().openDocument(
        static_cast<const uint8_t *>(data), len, &pageCount, &error);
    if (handle <= 0) {
        return throwError(env, error.c_str());
    }

    napi_value result = nullptr;
    napi_create_int32(env, handle, &result);
    return result;
}

// getPageCount(handle: number): number
napi_value GetPageCount(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 1) {
        return throwError(env, "getPageCount 需要 1 个句柄参数");
    }
    int32_t handle = 0;
    if (!getInt32(env, args[0], &handle)) return nullptr;

    int pages = MuPdfEngine::instance().pageCount(handle);
    if (pages < 0) pages = 0;
    napi_value result = nullptr;
    napi_create_int32(env, pages, &result);
    return result;
}

// renderPage(handle, pageIndex, zoom): { pixels: ArrayBuffer, width, height, stride }
napi_value RenderPage(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 3) {
        return throwError(env, "renderPage 需要 3 个参数 (handle, pageIndex, zoom)");
    }
    int32_t handle = 0;
    int32_t pageIndex = 0;
    double zoom = 1.0;
    if (!getInt32(env, args[0], &handle)) return nullptr;
    if (!getInt32(env, args[1], &pageIndex)) return nullptr;
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, args[2], &type) != napi_ok || type != napi_number) {
        return throwError(env, "zoom 必须为数字");
    }
    napi_get_value_double(env, args[2], &zoom);

    RenderedPage page;
    std::string error;
    bool ok = MuPdfEngine::instance().renderPage(
        handle, pageIndex, static_cast<float>(zoom), &page, &error);
    if (!ok) {
        return throwError(env, error.c_str());
    }

    napi_value result = nullptr;
    napi_create_object(env, &result);

    // 用 external arraybuffer 零拷贝包装像素数据：
    // napi_create_buffer_copy / napi_create_arraybuffer 在本机 OHOS 上对 >=2MB
    // 的缓冲区会失败，导致放大后页面空白。external buffer 由 native malloc，
    // JS 侧通过 ArrayBuffer 视图访问，GC 时回调 freePixelBuffer 释放。
    const size_t bufSize = page.pixels.size();
    void *externalData = bufSize ? std::malloc(bufSize) : nullptr;
    if (bufSize && !externalData) {
        return throwError(env, "分配像素内存失败");
    }
    if (externalData) {
        std::memcpy(externalData, page.pixels.data(), bufSize);
    }
    napi_value pixels = nullptr;
    napi_status st = napi_create_external_arraybuffer(
        env, externalData, bufSize, freePixelBuffer, nullptr, &pixels);
    char dbg[160];
    snprintf(dbg, sizeof(dbg), "bufSize=%zu status=%d wh=%dx%d stride=%d",
             bufSize, (int)st, page.width, page.height, page.stride);
    OH_LOG_INFO(LOG_APP, "RenderPage %{public}s", dbg);
    if (st != napi_ok || !pixels) {
        std::free(externalData);
        return throwError(env, "创建像素缓冲区失败");
    }
    napi_set_named_property(env, result, "pixels", pixels);

    napi_value width = nullptr, height = nullptr, stride = nullptr;
    napi_create_int32(env, page.width, &width);
    napi_create_int32(env, page.height, &height);
    napi_create_int32(env, page.stride, &stride);
    napi_set_named_property(env, result, "width", width);
    napi_set_named_property(env, result, "height", height);
    napi_set_named_property(env, result, "stride", stride);
    return result;
}

// closeDocument(handle: number): void
napi_value CloseDocument(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 1) {
        return throwError(env, "closeDocument 需要 1 个句柄参数");
    }
    int32_t handle = 0;
    if (!getInt32(env, args[0], &handle)) return nullptr;
    MuPdfEngine::instance().closeDocument(handle);
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

// closeAll(): void
napi_value CloseAll(napi_env env, napi_callback_info info) {
    MuPdfEngine::instance().closeAll();
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor descriptors[] = {
        {"openDocument", nullptr, OpenDocument, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getPageCount", nullptr, GetPageCount, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"renderPage", nullptr, RenderPage, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"closeDocument", nullptr, CloseDocument, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"closeAll", nullptr, CloseAll, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
    OH_LOG_INFO(LOG_APP, "MuPdfNapi module initialized");
    return exports;
}

} // namespace

EXTERN_C_START
static napi_module mupdfNapiModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "mupdfnapi",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterMuPdfNapiModule() {
    napi_module_register(&mupdfNapiModule);
}
EXTERN_C_END
