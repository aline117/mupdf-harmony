import image from '@ohos.multimedia.image';
import { BusinessError } from '@ohos.base';
import hilog from '@ohos.hilog';
import mupdf, { RenderResult } from 'libmupdfnapi.so';

const TAG = 'MuPdfApi';
const DOMAIN = 0x3200;

/**
 * MuPDF NAPI 的 ArkTS 封装。
 * 负责：文件读取 -> 打开文档 -> 渲染页 -> 生成 PixelMap。
 */
export class MuPdfApi {
  private handle: number = -1;
  private pageCount: number = 0;

  /** 释放当前文档 */
  close(): void {
    if (this.handle > 0) {
      try {
        mupdf.closeDocument(this.handle);
      } catch (e) {
        // 忽略关闭异常
      }
      this.handle = -1;
    }
    this.pageCount = 0;
  }

  /**
   * 用文件二进制数据打开 PDF。
   * @param data 从 fs.readSync 读出的 ArrayBuffer
   * @returns 文档页数
   */
  open(data: ArrayBuffer): number {
    this.close();
    this.handle = mupdf.openDocument(data);
    this.pageCount = mupdf.getPageCount(this.handle);
    return this.pageCount;
  }

  getPageTotal(): number {
    return this.pageCount;
  }

  isOpen(): boolean {
    return this.handle > 0;
  }

  /**
   * 渲染指定页为 PixelMap。
   * @param pageIndex 从 0 开始的页序号
   * @param zoom 缩放系数（1.0 为 72dpi 基准）
   */
  async renderPage(pageIndex: number, zoom: number): Promise<image.PixelMap> {
    if (this.handle <= 0) {
      throw new Error('文档尚未打开');
    }
    const result: RenderResult = mupdf.renderPage(this.handle, pageIndex, zoom);
    hilog.info(DOMAIN, TAG,
      'renderPage: %{public}d x %{public}d bytes=%{public}d stride=%{public}d',
      result.width, result.height, result.pixels.byteLength, result.stride);
    const opts: image.InitializationOptions = {
      size: { height: result.height, width: result.width },
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      alphaType: image.AlphaType.UNPREMUL
    };
    const pixelMap = await image.createPixelMap(result.pixels, opts);
    hilog.info(DOMAIN, TAG, 'createPixelMap done');
    return pixelMap;
  }
}
