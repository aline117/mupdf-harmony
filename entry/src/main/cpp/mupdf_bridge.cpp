#include "mupdf_bridge.h"

#include <algorithm>
#include <utility>

namespace mupdf_harmony {

namespace {

// 把 MuPDF 的 fz_catch 异常消息转成 std::string
std::string caughtMessage(fz_context *ctx) {
    const char *msg = fz_caught_message(ctx);
    return msg ? std::string(msg) : std::string("unknown MuPDF error");
}

} // namespace

MuPdfEngine::MuPdfEngine() : ctx_(nullptr), nextHandle_(1) {
    ctx_ = fz_new_context(nullptr, nullptr, FZ_STORE_UNLIMITED);
    if (ctx_) {
        fz_try(ctx_) { fz_register_document_handlers(ctx_); }
        fz_catch(ctx_) { /* 注册失败时上下文仍在，后续 open 会报错 */ }
    }
}

MuPdfEngine::~MuPdfEngine() {
    closeAll();
    if (ctx_) {
        fz_drop_context(ctx_);
        ctx_ = nullptr;
    }
}

MuPdfEngine &MuPdfEngine::instance() {
    static MuPdfEngine engine;
    return engine;
}

int MuPdfEngine::openDocument(const uint8_t *data, size_t len, int *pageCount, std::string *error) {
    if (pageCount) *pageCount = 0;
    if (!ctx_) {
        if (error) *error = "MuPDF context 初始化失败";
        return 0;
    }
    if (!data || len == 0) {
        if (error) *error = "PDF 数据为空";
        return 0;
    }

    std::lock_guard<std::mutex> lock(mutex_);
    int handle = 0;
    DocEntry entry{nullptr, nullptr, {}};
    entry.ownedData.assign(data, data + len);

    fz_var(handle);
    fz_try(ctx_) {
        entry.stream = fz_open_memory(ctx_, entry.ownedData.data(), entry.ownedData.size());
        // "pdf" 作为 magic，让 MuPDF 使用 PDF 处理器；即使扩展名未知也能识别
        entry.doc = fz_open_document_with_stream(ctx_, "pdf", entry.stream);
        int pages = fz_count_pages(ctx_, entry.doc);
        handle = nextHandle_++;
        docs_.emplace(handle, std::move(entry));
        if (pageCount) *pageCount = pages;
    }
    fz_catch(ctx_) {
        if (error) *error = caughtMessage(ctx_);
        if (entry.doc) fz_drop_document(ctx_, entry.doc);
        if (entry.stream) fz_drop_stream(ctx_, entry.stream);
        handle = 0;
    }
    return handle;
}

bool MuPdfEngine::renderPage(int handle, int pageIndex, float zoom, RenderedPage *out, std::string *error) {
    if (!ctx_ || !out) {
        if (error) *error = "引擎未初始化或输出为空";
        return false;
    }
    if (!(zoom > 0.0f) || zoom > 8.0f) {
        if (error) *error = "缩放比例超出范围";
        return false;
    }

    std::lock_guard<std::mutex> lock(mutex_);
    auto it = docs_.find(handle);
    if (it == docs_.end()) {
        if (error) *error = "无效的文档句柄";
        return false;
    }
    fz_document *doc = it->second.doc;
    int pages = fz_count_pages(ctx_, doc);
    if (pageIndex < 0 || pageIndex >= pages) {
        if (error) *error = "页码超出范围";
        return false;
    }

    fz_pixmap *pixmap = nullptr;
    bool ok = true;
    fz_var(pixmap);
    fz_try(ctx_) {
        fz_matrix ctm = fz_scale(zoom, zoom);
        // 使用 RGB 色彩空间 + alpha，得到 RGBA8888；不透明页面 alpha 恒为 255
        pixmap = fz_new_pixmap_from_page_number(ctx_, doc, pageIndex, ctm, fz_device_rgb(ctx_), 1);

        int w = fz_pixmap_width(ctx_, pixmap);
        int h = fz_pixmap_height(ctx_, pixmap);
        int n = fz_pixmap_components(ctx_, pixmap); // 期望 4
        int stride = fz_pixmap_stride(ctx_, pixmap);
        unsigned char *samples = fz_pixmap_samples(ctx_, pixmap);

        out->width = w;
        out->height = h;
        out->components = n;
        out->stride = stride;

        if (n == 4 && stride == w * 4) {
            out->pixels.assign(samples, samples + static_cast<size_t>(stride) * h);
        } else if (n >= 1) {
            // 非 RGBA 或存在行对齐填充：转换为紧密排列的 RGBA8888
            size_t dstStride = static_cast<size_t>(w) * 4;
            out->stride = static_cast<int>(dstStride);
            out->pixels.resize(dstStride * h);
            for (int y = 0; y < h; ++y) {
                unsigned char *src = samples + static_cast<size_t>(y) * stride;
                unsigned char *dst = out->pixels.data() + static_cast<size_t>(y) * dstStride;
                for (int x = 0; x < w; ++x) {
                    const unsigned char *s = src + static_cast<size_t>(x) * n;
                    unsigned char *d = dst + static_cast<size_t>(x) * 4;
                    if (n >= 3) {
                        d[0] = s[0]; d[1] = s[1]; d[2] = s[2];
                        d[3] = (n == 4) ? s[3] : 255;
                    } else {
                        d[0] = d[1] = d[2] = s[0];
                        d[3] = 255;
                    }
                }
            }
        } else {
            ok = false;
            if (error) *error = "不支持的颜色通道数";
        }
    }
    fz_always(ctx_) {
        if (pixmap) fz_drop_pixmap(ctx_, pixmap);
    }
    fz_catch(ctx_) {
        ok = false;
        if (error) *error = caughtMessage(ctx_);
    }
    return ok;
}

int MuPdfEngine::pageCount(int handle) {
    if (!ctx_) return 0;
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = docs_.find(handle);
    if (it == docs_.end()) return 0;
    return fz_count_pages(ctx_, it->second.doc);
}

void MuPdfEngine::closeDocument(int handle) {
    if (!ctx_) return;
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = docs_.find(handle);
    if (it == docs_.end()) return;
    fz_drop_document(ctx_, it->second.doc);
    if (it->second.stream) fz_drop_stream(ctx_, it->second.stream);
    // ownedData 随 DocEntry 析构自动释放
    docs_.erase(it);
}

void MuPdfEngine::closeAll() {
    if (!ctx_) {
        docs_.clear();
        return;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto &kv : docs_) {
        fz_drop_document(ctx_, kv.second.doc);
        if (kv.second.stream) fz_drop_stream(ctx_, kv.second.stream);
    }
    docs_.clear();
}

} // namespace mupdf_harmony
