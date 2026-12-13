import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { Store } from './Store';

/**
 * 首页自定义背景图。图片由系统照片选择器选出后复制到应用私有目录，
 * 只保存本地路径，不读取网络，也不上传。
 */
export class BackgroundStore {
  private static dir(): string {
    return Store.getFilesDir() + '/backgrounds';
  }

  static ensureDir(): void {
    const dir: string = BackgroundStore.dir();
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
  }

  static async pick(context: common.UIAbilityContext): Promise<string> {
    const options: picker.PhotoSelectOptions = new picker.PhotoSelectOptions();
    options.MIMEType = picker.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = 1;
    const photoPicker: picker.PhotoViewPicker = new picker.PhotoViewPicker();
    const result: picker.PhotoSelectResult = await photoPicker.select(options);
    if (result.photoUris === undefined || result.photoUris.length === 0) {
      return '';
    }
    BackgroundStore.ensureDir();
    const source: string = result.photoUris[0];
    const ext: string = BackgroundStore.extension(source);
    const target: string = BackgroundStore.dir() + '/custom-' + Date.now() + ext;
    const file = fs.openSync(source, fs.OpenMode.READ_ONLY);
    try {
      fs.copyFileSync(file.fd, target);
    } finally {
      fs.closeSync(file);
    }
    return target;
  }

  static remove(path: string): void {
    if (path.length === 0) {
      return;
    }
    try {
      fs.unlinkSync(path);
    } catch (e) {
      // 文件可能已被系统清理，忽略
    }
  }

  private static extension(uri: string): string {
    const lower: string = uri.toLowerCase();
    if (lower.indexOf('.png') >= 0) {
      return '.png';
    }
    if (lower.indexOf('.webp') >= 0) {
      return '.webp';
    }
    return '.jpg';
  }
}
