export interface RenderResult {
  pixels: ArrayBuffer;
  width: number;
  height: number;
  stride: number;
}

/** 用 PDF 文件的二进制数据打开文档，返回正整数句柄 */
export function openDocument(data: ArrayBuffer): number;

/** 获取文档总页数 */
export function getPageCount(handle: number): number;

/** 渲染指定页（pageIndex 从 0 开始）为 RGBA8888 像素数据 */
export function renderPage(handle: number, pageIndex: number, zoom: number): RenderResult;

/** 关闭单个文档 */
export function closeDocument(handle: number): void;

/** 关闭全部文档 */
export function closeAll(): void;
