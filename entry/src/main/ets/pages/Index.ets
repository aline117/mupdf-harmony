import image from '@ohos.multimedia.image';
import picker from '@ohos.file.picker';
import fs from '@ohos.file.fs';
import hilog from '@ohos.hilog';
import { BusinessError } from '@ohos.base';
import { MuPdfApi } from '../common/MuPdfApi';

const TAG = 'MuPdfReader';
const DOMAIN = 0x3200;

enum ReadMode {
  Single = 0,
  Continuous = 1
}

interface PageView {
  index: number;
  pixelMap: image.PixelMap;
  width: number;
  height: number;
}

@Entry
@Component
struct Index {
  @State private pageTitle: string = 'MuPDF 阅读器';
  @State private pageIndex: number = 0;
  @State private pageTotal: number = 0;
  @State private zoom: number = 1.0;
  @State private pageViews: PageView[] = [];
  @State private isLoading: boolean = false;
  @State private tipText: string = '点击右上角「打开」选择本地 PDF';
  @State private readMode: ReadMode = ReadMode.Continuous;
  @State private pageInputText: string = '1';
  @State private showFind: boolean = false;
  @State private findText: string = '';
  @State private viewHeight: number = 0;
  @State private pageHeights: number[] = [];

  private readonly api: MuPdfApi = new MuPdfApi();
  // 缩放步长：每次点击 +/- 变化 5%
  private readonly zoomStep: number = 0.05;
  private readonly zoomMin: number = 0.5;
  private readonly zoomMax: number = 2.0;
  // 连续模式下最多同时保留的页面数，避免大文档占满内存
  private readonly maxContinuousPages: number = 12;

  private continuousStart: number = 0;
  private continuousEnd: number = -1;
  private loadingMore: boolean = false;
  private lastPrependTs: number = 0;

  aboutToDisappear(): void {
    this.api.close();
    this.releaseViews(this.pageViews);
    this.pageViews = [];
  }

  /** 释放已经不再显示的 PixelMap */
  private releaseViews(views: PageView[]): void {
    for (const v of views) {
      try {
        v.pixelMap.release();
      } catch (e) {
        // 忽略重复释放异常
      }
    }
  }

  /** 替换页面列表；旧 PixelMap 延迟释放，避免界面引用到已释放对象 */
  private replaceViews(newViews: PageView[]): void {
    const oldViews: PageView[] = this.pageViews;
    this.pageViews = newViews;
    if (oldViews.length > 0) {
      setTimeout(() => {
        this.releaseViews(oldViews);
      }, 0);
    }
  }

  /**
   * 打开文件选择器，读取选中 PDF 的字节并交给 native 打开。
   */
  private async openPdf(): Promise<void> {
    try {
      const documentPicker = new picker.DocumentViewPicker();
      const options = new picker.DocumentSelectOptions();
      options.fileSuffixFilters = ['.pdf'];
      const result: Array<string> = await documentPicker.select(options);
      if (result.length === 0) {
        return;
      }
      const uri = result[0];
      this.pageTitle = this.fileNameOf(uri);
      await this.loadFromUri(uri);
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'openPdf failed: %{public}s', JSON.stringify(e));
      this.tipText = `打开失败：${(e as Error).message ?? '未知错误'}`;
    }
  }

  private async loadFromUri(uri: string): Promise<void> {
    let file: fs.File | undefined = undefined;
    try {
      file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(file.fd);
      if (stat.size <= 0) {
        this.tipText = '文件为空';
        return;
      }
      const buffer = new ArrayBuffer(stat.size);
      const bytesRead = fs.readSync(file.fd, buffer);
      if (bytesRead !== stat.size) {
        hilog.warn(DOMAIN, TAG, '部分读取: %{public}d / %{public}d', bytesRead, stat.size);
      }

      const pages = this.api.open(buffer);
      if (pages <= 0) {
        this.tipText = '不是有效的 PDF 文件';
        return;
      }
      this.releaseViews(this.pageViews);
      this.pageViews = [];
      this.pageTotal = pages;
      this.pageIndex = 0;
      this.zoom = 1.0;
      this.pageInputText = '1';
      this.readMode = ReadMode.Continuous;
      this.pageHeights = [];
      for (let i = 0; i < pages; i++) {
        this.pageHeights.push(0);
      }
      this.continuousStart = 0;
      this.continuousEnd = -1;
      this.showFind = false;
      this.findText = '';
      await this.renderCurrent();
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'loadFromUri failed: %{public}s', JSON.stringify(e));
      this.tipText = `读取失败：${(e as Error).message ?? '未知错误'}`;
    } finally {
      if (file) {
        try {
          fs.closeSync(file);
        } catch (closeErr) {
          hilog.warn(DOMAIN, TAG, 'closeSync failed: %{public}s', JSON.stringify(closeErr));
        }
      }
    }
  }

  /**
   * 渲染当前视图：单页模式只渲染当前页；连续模式渲染当前页附近窗口。
   */
  private async renderCurrent(): Promise<void> {
    if (!this.api.isOpen()) {
      return;
    }
    this.isLoading = true;
    try {
      const indices: number[] = [];
      if (this.readMode === ReadMode.Single) {
        indices.push(this.pageIndex);
      } else {
        const start = Math.max(0, this.pageIndex - 1);
        const end = Math.min(this.pageTotal - 1, this.pageIndex + 1);
        for (let i = start; i <= end && indices.length < this.maxContinuousPages; i++) {
          indices.push(i);
        }
        this.continuousStart = start;
        this.continuousEnd = indices.length > 0 ? indices[indices.length - 1] : end;
      }

      // UI 百分比直接对应渲染倍率：100% = 1.0（72dpi 基准），不再乘额外系数
      const zoom = this.zoom;
      hilog.info(DOMAIN, TAG, 'renderPage: page=%{public}d zoomPct=%{public}d count=%{public}d',
        this.pageIndex, Math.round(zoom * 100), indices.length);

      const newViews: PageView[] = [];
      for (const idx of indices) {
        const pixelMap = await this.api.renderPage(idx, zoom);
        const info = pixelMap.getImageInfoSync();
        newViews.push({
          index: idx,
          pixelMap: pixelMap,
          width: info.size.width,
          height: info.size.height
        });
      }
      this.replaceViews(newViews);
      this.pageInputText = String(this.pageIndex + 1);
      this.tipText = '';
    } catch (err) {
      const e = err as BusinessError;
      const msg = e && e.message ? e.message : String(err);
      const code = e && e.code ? e.code : -1;
      hilog.error(DOMAIN, TAG, 'renderPage failed code=%{public}d msg=%{public}s',
        code, msg);
      this.tipText = `渲染失败：${msg}`;
    } finally {
      this.isLoading = false;
    }
  }

  /** 连续滚动时按需加载前/后一页，并限制同时驻留的页数 */
  private async loadAdjacentPage(direction: number): Promise<void> {
    if (this.readMode !== ReadMode.Continuous || this.loadingMore || !this.api.isOpen()) {
      return;
    }
    if (direction < 0) {
      const now = Date.now();
      if (now - this.lastPrependTs < 800) {
        return;
      }
      this.lastPrependTs = now;
    }
    const target = direction > 0 ? this.continuousEnd + 1 : this.continuousStart - 1;
    if (target < 0 || target >= this.pageTotal || target === this.pageIndex) {
      return;
    }
    this.loadingMore = true;
    try {
      const current: PageView[] = this.pageViews.slice();
      const loadedCount = this.continuousEnd - this.continuousStart + 1;
      if (loadedCount >= this.maxContinuousPages) {
        if (direction > 0) {
          const removed = current.shift();
          if (removed) {
            const pm = removed.pixelMap;
            setTimeout(() => {
              try { pm.release(); } catch (e) { }
            }, 0);
          }
          this.continuousStart += 1;
        } else {
          const removed = current.pop();
          if (removed) {
            const pm = removed.pixelMap;
            setTimeout(() => {
              try { pm.release(); } catch (e) { }
            }, 0);
          }
          this.continuousEnd -= 1;
        }
      }
      const pixelMap = await this.api.renderPage(target, this.zoom);
      const info = pixelMap.getImageInfoSync();
      const view: PageView = {
        index: target,
        pixelMap: pixelMap,
        width: info.size.width,
        height: info.size.height
      };
      if (direction > 0) {
        current.push(view);
        this.continuousEnd = target;
      } else {
        current.unshift(view);
        this.continuousStart = target;
      }
      this.pageViews = current;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'loadAdjacentPage failed: %{public}s', JSON.stringify(err));
    } finally {
      this.loadingMore = false;
    }
  }

  private async nextPage(): Promise<void> {
    if (this.pageIndex < this.pageTotal - 1) {
      this.pageIndex += 1;
      await this.renderCurrent();
    }
  }

  private async prevPage(): Promise<void> {
    if (this.pageIndex > 0) {
      this.pageIndex -= 1;
      await this.renderCurrent();
    }
  }

  private async setZoom(value: number): Promise<void> {
    const clamped = Math.min(this.zoomMax, Math.max(this.zoomMin, value));
    if (Math.abs(clamped - this.zoom) < 0.001) {
      return;
    }
    this.zoom = clamped;
    await this.renderCurrent();
  }

  private async zoomIn(): Promise<void> {
    await this.setZoom(this.zoom + this.zoomStep);
  }

  private async zoomOut(): Promise<void> {
    await this.setZoom(this.zoom - this.zoomStep);
  }

  private async toggleReadMode(): Promise<void> {
    this.readMode = this.readMode === ReadMode.Single ? ReadMode.Continuous : ReadMode.Single;
    await this.renderCurrent();
  }

  private async jumpToPage(pageNo: number): Promise<void> {
    if (this.pageTotal <= 0 || isNaN(pageNo)) {
      return;
    }
    const target = Math.max(1, Math.min(this.pageTotal, Math.floor(pageNo)));
    if (target - 1 === this.pageIndex) {
      return;
    }
    this.pageIndex = target - 1;
    await this.renderCurrent();
  }

  private jumpFromInput(): void {
    const n = parseInt(this.pageInputText, 10);
    if (!isNaN(n)) {
      this.jumpToPage(n);
    } else {
      this.pageInputText = String(this.pageIndex + 1);
    }
  }

  private jumpFromFind(): void {
    const n = parseInt(this.findText, 10);
    if (!isNaN(n)) {
      this.jumpToPage(n);
      this.showFind = false;
    } else {
      this.tipText = '查找失败：请输入有效页码';
    }
  }

  /** 连续模式下，根据滚动位置推算当前可见页并更新页码 */
  private updatePageByScroll(yOffset: number): void {
    if (this.readMode !== ReadMode.Continuous || this.pageTotal <= 0) {
      return;
    }
    const targetY = yOffset + this.viewHeight / 2;
    let accumulated = 0;
    for (let i = 0; i < this.pageTotal; i++) {
      const h = i < this.pageHeights.length ? this.pageHeights[i] : 0;
      if (h <= 0) {
        continue;
      }
      if (targetY >= accumulated && targetY < accumulated + h) {
        if (i !== this.pageIndex) {
          this.pageIndex = i;
          this.pageInputText = String(i + 1);
        }
        return;
      }
      accumulated += h;
    }
  }

  /** 记录每页在屏幕上的实际高度，供滚动计算使用 */
  private setPageHeight(index: number, height: number): void {
    if (index < 0 || index >= this.pageTotal || height <= 0) {
      return;
    }
    const heights = this.pageHeights.slice();
    heights[index] = height;
    this.pageHeights = heights;
  }

  private fileNameOf(uri: string): string {
    if (!uri) {
      return '';
    }
    // picker 返回的 URI 中，中文文件名通常是百分号编码（%E4%B8%AD...），
    // 直接截取末段会显示成乱码，这里先去掉 query/fragment 再解码。
    let name: string = uri;
    const queryAt = name.indexOf('?');
    if (queryAt >= 0) {
      name = name.substring(0, queryAt);
    }
    const fragmentAt = name.indexOf('#');
    if (fragmentAt >= 0) {
      name = name.substring(0, fragmentAt);
    }
    const parts = name.split('/');
    name = parts.length > 0 ? parts[parts.length - 1] : name;
    try {
      name = decodeURIComponent(name);
    } catch (e) {
      // 非法百分号序列时保留原始字符串，避免标题整体为空
    }
    return name || uri;
  }

  build() {
    Column() {
      // 顶部标题栏
      Row() {
        Text(this.pageTitle)
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Button('打开')
          .height(32)
          .fontSize(14)
          .onClick(() => this.openPdf())
      }
      .width('100%')
      .height(52)
      .padding({ left: 16, right: 16 })
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 4, color: '#1A000000', offsetY: 2 })

      // 文档显示区
      Stack() {
        if (this.pageViews.length > 0) {
          Scroll() {
            Column() {
              ForEach(this.readMode === ReadMode.Single ? this.pageViews.slice(0, 1) : this.pageViews,
                (view: PageView) => {
                  Column() {
                    Image(view.pixelMap)
                      .objectFit(ImageFit.Contain)
                      .width('100%')
                      .height('100%')
                      .backgroundColor('#FFFFFF')
                  }
                  .width('100%')
                  .aspectRatio(view.width / view.height)
                  .margin({
                    bottom: this.readMode === ReadMode.Continuous ? 8 : 0
                  })
                  .onAreaChange((_oldValue: Area, newValue: Area) => {
                    this.setPageHeight(view.index, newValue.height as number);
                  })
                },
                (view: PageView) => String(view.index))
            }
            .width('100%')
          }
          .width('100%')
          .height('100%')
          .align(Alignment.Top)
          .onAreaChange((_oldValue: Area, newValue: Area) => {
            this.viewHeight = newValue.height as number;
          })
          .onReachEnd(() => {
            if (this.readMode === ReadMode.Continuous) {
              this.loadAdjacentPage(1);
            }
          })
          .onScroll((_xOffset: number, yOffset: number) => {
            if (this.readMode === ReadMode.Continuous) {
              this.updatePageByScroll(yOffset);
              if (yOffset < 8) {
                this.loadAdjacentPage(-1);
              }
            }
          })
        } else {
          Column() {
            Text(this.tipText)
              .fontSize(15)
              .fontColor('#888888')
              .textAlign(TextAlign.Center)
              .padding(24)
            Button('打开 PDF')
              .onClick(() => this.openPdf())
              .margin({ top: 16 })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        }

        if (this.isLoading) {
          Column() {
            LoadingProgress()
              .width(48)
              .height(48)
              .color('#0A59F7')
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor('#66FFFFFF')
        }
      }
      .layoutWeight(1)
      .width('100%')
      .backgroundColor('#FFFFFF')

      // 查找栏（从「⋯」菜单打开，用于按页码快速跳转）
      if (this.showFind) {
        Row() {
          Text('查找:')
            .fontSize(14)
            .fontColor('#333333')
            .margin({ right: 8 })
          TextInput({ text: this.findText, placeholder: '输入页码' })
            .width(140)
            .height(32)
            .fontSize(14)
            .backgroundColor('#F5F5F5')
            .onChange((value: string) => {
              this.findText = value;
            })
            .onSubmit(() => {
              this.jumpFromFind();
            })
          Button('跳转')
            .height(32)
            .fontSize(14)
            .margin({ left: 8 })
            .onClick(() => this.jumpFromFind())
          Button('关闭')
            .height(32)
            .fontSize(14)
            .margin({ left: 8 })
            .onClick(() => {
              this.showFind = false;
            })
        }
        .width('100%')
        .height(48)
        .padding({ left: 12, right: 12 })
        .backgroundColor('#FAFAFA')
      }

      // 底部工具栏：页码 / 上一页 / 下一页 / 阅读模式 / 缩小 / 放大 / 更多
      Row() {
        TextInput({ text: this.pageInputText })
          .width(56)
          .height(32)
          .fontSize(14)
          .textAlign(TextAlign.Center)
          .backgroundColor('#F5F5F5')
          .onChange((value: string) => {
            this.pageInputText = value;
          })
          .onSubmit(() => {
            this.jumpFromInput();
          })

        Text(`/ ${this.pageTotal}`)
          .fontSize(12)
          .fontColor('#666666')
          .margin({ left: 4, right: 8 })

        Button() {
          Image($r('app.media.ic_prev'))
            .width(20)
            .height(20)
        }
          .width(36)
          .height(36)
          .backgroundColor('#FFFFFF')
          .enabled(this.pageIndex > 0)
          .onClick(() => this.prevPage())

        Button() {
          Image($r('app.media.ic_next'))
            .width(20)
            .height(20)
        }
          .width(36)
          .height(36)
          .backgroundColor('#FFFFFF')
          .margin({ left: 4 })
          .enabled(this.pageIndex < this.pageTotal - 1)
          .onClick(() => this.nextPage())

        Button() {
          Image(this.readMode === ReadMode.Single
            ? $r('app.media.ic_single')
            : $r('app.media.ic_continuous'))
            .width(20)
            .height(20)
        }
          .width(40)
          .height(36)
          .backgroundColor(this.readMode === ReadMode.Continuous ? '#E3F0FF' : '#FFFFFF')
          .margin({ left: 8 })
          .onClick(() => this.toggleReadMode())

        Button() {
          Image($r('app.media.ic_zoom_out'))
            .width(20)
            .height(20)
        }
          .width(36)
          .height(36)
          .backgroundColor('#FFFFFF')
          .margin({ left: 8 })
          .onClick(() => this.zoomOut())

        Text(`${Math.round(this.zoom * 100)}%`)
          .fontSize(12)
          .fontColor('#333333')
          .width(46)
          .textAlign(TextAlign.Center)

        Button() {
          Image($r('app.media.ic_zoom_in'))
            .width(20)
            .height(20)
        }
          .width(36)
          .height(36)
          .backgroundColor('#FFFFFF')
          .onClick(() => this.zoomIn())

        Button() {
          Image($r('app.media.ic_more'))
            .width(20)
            .height(20)
        }
          .width(38)
          .height(36)
          .backgroundColor('#FFFFFF')
          .margin({ left: 8 })
          .bindMenu([
            { value: '打开 PDF', action: () => { this.openPdf(); } },
            { value: this.showFind ? '关闭查找' : '查找', action: () => { this.showFind = !this.showFind; } },
            { value: this.readMode === ReadMode.Single ? '连续页面模式' : '单页模式',
              action: () => { this.toggleReadMode(); } },
            { value: '适合宽度 100%', action: () => { this.setZoom(1.0); } },
            { value: '50%', action: () => { this.setZoom(0.5); } },
            { value: '200%', action: () => { this.setZoom(2.0); } },
            { value: '关于', action: () => { this.tipText = 'MuPDF 阅读器 · HarmonyOS API 26'; } }
          ])
      }
      .width('100%')
      .height(52)
      .padding({ left: 8, right: 8 })
      .backgroundColor('#FFFFFF')
      .border({ width: { top: 1 }, color: '#EEEEEE' })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#EEEEEE')
  }
}
