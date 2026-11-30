#ifndef MUPDF_HARMONY_BRIDGE_H
#define MUPDF_HARMONY_BRIDGE_H

#include <cstddef>
#include <cstdint>
#include <map>
#include <mutex>
#include <string>
#include <vector>

extern "C" {
#include <mupdf/fitz.h>
}

namespace mupdf_harmony {

// 渲染结果：RGBA8888 像素数据（紧密排列，stride == width * 4）
struct RenderedPage {
    std::vector<uint8_t> pixels;
    int width = 0;
    int height = 0;
    int stride = 0;
    int components = 4;
};

// 全局单例：持有 fz_context 与已打开文档表
class MuPdfEngine {
public:
    static MuPdfEngine &instance();

    // 用内存数据打开 PDF，返回文档句柄（>0 成功），同时输出页数与错误信息
    int openDocument(const uint8_t *data, size_t len, int *pageCount, std::string *error);
    // 渲染指定页（pageIndex 从 0 开始）到 RGBA8888
    bool renderPage(int handle, int pageIndex, float zoom, RenderedPage *out, std::string *error);
    // 获取页数
    int pageCount(int handle);
    // 关闭单个文档
    void closeDocument(int handle);
    // 关闭全部文档
    void closeAll();

private:
    MuPdfEngine();
    ~MuPdfEngine();
    MuPdfEngine(const MuPdfEngine &) = delete;
    MuPdfEngine &operator=(const MuPdfEngine &) = delete;

    struct DocEntry {
        fz_document *doc;
        fz_stream *stream;
        std::vector<uint8_t> ownedData; // PDF 数据的持有者，保证生命周期
    };

    fz_context *ctx_;
    std::map<int, DocEntry> docs_;
    int nextHandle_;
    std::mutex mutex_;
};

} // namespace mupdf_harmony

#endif // MUPDF_HARMONY_BRIDGE_H
