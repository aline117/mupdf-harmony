import image from '@ohos.multimedia.image';
import picker from '@ohos.file.picker';
import fs from '@ohos.file.fs';
import hilog from '@ohos.hilog';
import { BusinessError } from '@ohos.base';
import { MuPdfApi } from '../common/MuPdfApi';

const TAG = 'MuPdfReader';
const DOMAIN = 0x3200;

@Entry
@Component
struct Index {
  @State private pageTitle: string = 'MuPDF 阅读器';
  @State private pageIndex: number = 0;
  @State private pageTotal: number = 0;
  @State private zoom: number = 1.0;
  @State private pixelMap: image.PixelMap | undefined = undefined;
  @State private isLoading: boolean = false;
  @State private tipText: string = '点击下方「打开 PDF」选择本地文件';

  private readonly api: MuPdfApi = new MuPdfApi();
  // 缩放步长：每次点击 +/- 变化 5%
  private readonly zoomStep: number = 0.05;
  private readonly zoomMin: number = 0.5;
  private readonly zoomMax: number = 2.0;

  aboutToDisappear(): void {
    this.api.close();
    if (this.pixelMap) {
      this.pixelMap.release();
      this.pixelMap = undefined;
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
      this.pageTotal = pages;
      this.pageIndex = 0;
      this.zoom = 1.0;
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
   * 渲染当前页并更新 PixelMap。
   */
  private async renderCurrent(): Promise<void> {
    if (!this.api.isOpen()) {
      return;
    }
    this.isLoading = true;
    try {
      // UI 百分比直接对应渲染倍率：100% = 1.0（72dpi 基准），不再乘额外系数
      const zoom = this.zoom;
      hilog.info(DOMAIN, TAG, 'renderPage: page=%{public}d zoomPct=%{public}d',
        this.pageIndex, Math.round(zoom * 100));
      const newPixelMap = await this.api.renderPage(this.pageIndex, zoom);
      if (this.pixelMap) {
        this.pixelMap.release();
      }
      this.pixelMap = newPixelMap;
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

  private async zoomIn(): Promise<void> {
    if (this.zoom < this.zoomMax) {
      this.zoom = Math.min(this.zoom + this.zoomStep, this.zoomMax);
      await this.renderCurrent();
    }
  }

  private async zoomOut(): Promise<void> {
    if (this.zoom > this.zoomMin) {
      this.zoom = Math.max(this.zoom - this.zoomStep, this.zoomMin);
      await this.renderCurrent();
    }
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
      }
      .width('100%')
      .height(56)
      .padding({ left: 16, right: 16 })
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 4, color: '#1A000000', offsetY: 2 })

      // 文档显示区
      Stack() {
        if (this.pixelMap) {
          Scroll() {
            Image(this.pixelMap)
              .objectFit(ImageFit.Contain)
              .width('100%')
              .backgroundColor('#FFFFFF')
          }
          .width('100%')
          .height('100%')
          .align(Alignment.Top)
        } else {
          Column() {
            Text(this.tipText)
              .fontSize(15)
              .fontColor('#888888')
              .textAlign(TextAlign.Center)
              .padding(24)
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

      // 底部控制栏
      Column() {
        Row() {
          Text(`第 ${this.pageIndex + 1} / ${this.pageTotal} 页`)
            .fontSize(14)
            .fontColor('#333333')
          Blank()
          Text(`${Math.round(this.zoom * 100)}%`)
            .fontSize(14)
            .fontColor('#333333')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 8 })

        Row() {
          Button('打开 PDF')
            .onClick(() => this.openPdf())
            .layoutWeight(1)
            .height(40)
            .margin({ right: 8 })

          Button('上一页')
            .onClick(() => this.prevPage())
            .layoutWeight(1)
            .height(40)
            .margin({ right: 8 })
            .enabled(this.pageIndex > 0)

          Button('下一页')
            .onClick(() => this.nextPage())
            .layoutWeight(1)
            .height(40)
            .enabled(this.pageIndex < this.pageTotal - 1)
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        Row() {
          Button('−')
            .onClick(() => this.zoomOut())
            .width(56)
            .height(40)
            .margin({ right: 8 })

          Button('+')
            .onClick(() => this.zoomIn())
            .width(56)
            .height(40)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 16 })
      }
      .width('100%')
      .backgroundColor('#F5F5F5')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#EEEEEE')
  }
}
