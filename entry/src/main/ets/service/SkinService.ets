import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Account, ACC_MICROSOFT } from '../model/Types';
import { Utf8 } from '../utils/Text';
import { Store } from './Store';

const TAG: string = 'EMCLSkin';
const DOMAIN: number = 0x0001;
const SKIN_API: string = 'https://api.minecraftservices.com/minecraft/profile/skins';

/** 皮肤文件检查结果 */
export interface SkinInfo {
  ok: boolean;
  width: number;
  height: number;
  /** classic / slim */
  variant: string;
  error: string;
}

/**
 * 皮肤服务。
 *
 * 能力边界要说清楚：
 * - 微软账户：可以真正上传到 Mojang，走 PUT /minecraft/profile/skins（multipart 二进制）
 * - 离线 / 第三方：Mojang 没有对应接口。第三方要上传到皮肤站自己的后台，
 *   离线账户的皮肤完全由服务端插件决定。这里只保存到本地并在界面上明确标注。
 */
export class SkinService {
  /** 皮肤本地目录 */
  static skinDir(): string {
    return Store.getFilesDir() + '/skins';
  }

  static localSkinPath(accountId: string): string {
    return SkinService.skinDir() + '/' + accountId + '.png';
  }

  static hasLocal(accountId: string): boolean {
    try {
      return fs.accessSync(SkinService.localSkinPath(accountId));
    } catch (e) {
      return false;
    }
  }

  /** 打开系统图片选择器，返回临时可读 uri；用户取消返回空串 */
  static async pickImage(): Promise<string> {
    try {
      const picker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
      const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const result: photoAccessHelper.PhotoSelectResult = await picker.select(options);
      if (result.photoUris === undefined || result.photoUris === null || result.photoUris.length === 0) {
        return '';
      }
      return result.photoUris[0];
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'pick failed: %{public}s', err.message);
      throw new Error('打开相册失败：' + err.message);
    }
  }

  /** 按 uri 读成字节 */
  static readBytes(uri: string): Uint8Array {
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const stat: fs.Stat = fs.statSync(uri);
      const size: number = stat.size;
      if (size <= 0) {
        throw new Error('图片内容为空');
      }
      if (size > 4 * 1024 * 1024) {
        throw new Error('图片超过 4 MB，请压缩后再试');
      }
      const buf: ArrayBuffer = new ArrayBuffer(size);
      const read: number = fs.readSync(file.fd, buf);
      if (read <= 0) {
        throw new Error('读取图片失败');
      }
      return new Uint8Array(buf);
    } finally {
      fs.closeSync(file);
    }
  }

  /**
   * 读取打包在 rawfile 里的内置皮肤（官方 9 款默认皮肤）。
   * 走 rawfile 而不是网络，保证离线可用、不依赖任何第三方图床。
   */
  static readRaw(context: common.UIAbilityContext, file: string): Uint8Array {
    try {
      const bytes: Uint8Array = context.resourceManager.getRawFileContentSync(file);
      if (bytes === undefined || bytes === null || bytes.length === 0) {
        throw new Error('内置皮肤为空');
      }
      return bytes;
    } catch (e) {
      const err: Error = e as Error;
      hilog.error(DOMAIN, TAG, 'readRaw %{public}s failed', file);
      throw new Error('读取内置皮肤失败：' + err.message);
    }
  }

  /**
   * 检查是不是合规的 Minecraft 皮肤 PNG。
   * 直接解析 PNG 头部的 IHDR，而不是相信扩展名——
   * 用户从相册里选的可能是一张任意尺寸的照片。
   */
  static inspect(bytes: Uint8Array): SkinInfo {
    if (bytes.length < 24) {
      return SkinService.bad('文件太小，不是有效的 PNG');
    }
    const sig: number[] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    for (let i = 0; i < 8; i++) {
      if (bytes[i] !== sig[i]) {
        return SkinService.bad('不是 PNG 图片（只支持 PNG）');
      }
    }
    // IHDR: 4 字节长度 + 4 字节类型 + 4 字节宽 + 4 字节高
    const type: string = String.fromCharCode(bytes[12], bytes[13], bytes[14], bytes[15]);
    if (type !== 'IHDR') {
      return SkinService.bad('PNG 结构异常，缺少 IHDR');
    }
    const width: number = SkinService.u32(bytes, 16);
    const height: number = SkinService.u32(bytes, 20);

    if (width === 64 && height === 64) {
      return SkinService.good(width, height, 'classic');
    }
    if (width === 64 && height === 32) {
      // 旧版皮肤，只有 classic 一种模型
      return SkinService.good(width, height, 'classic');
    }
    if (width === 128 && height === 128) {
      return SkinService.good(width, height, 'classic');
    }
    return SkinService.bad('尺寸为 ' + width + '×' + height + '，皮肤必须是 64×64、64×32 或 128×128');
  }

  private static u32(b: Uint8Array, off: number): number {
    return ((b[off] & 0xFF) << 24) | ((b[off + 1] & 0xFF) << 16) | ((b[off + 2] & 0xFF) << 8) | (b[off + 3] & 0xFF);
  }

  private static good(w: number, h: number, variant: string): SkinInfo {
    const r: SkinInfo = { ok: true, width: w, height: h, variant: variant, error: '' };
    return r;
  }

  private static bad(msg: string): SkinInfo {
    const r: SkinInfo = { ok: false, width: 0, height: 0, variant: '', error: msg };
    return r;
  }

  /** 把皮肤存到本地，用于预览与离线记录 */
  static saveLocal(accountId: string, bytes: Uint8Array): string {
    const dir: string = SkinService.skinDir();
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
    } catch (e) {
      // 已存在则忽略
    }
    const path: string = SkinService.localSkinPath(accountId);
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, bytes.buffer);
    } finally {
      fs.closeSync(file);
    }
    return path;
  }

  /**
   * 上传皮肤到 Mojang（仅微软账户）。
   * 手工拼 multipart：头部 + PNG 二进制 + 尾部，整体作为 ArrayBuffer 发给 http。
   */
  static async uploadToMicrosoft(acc: Account, bytes: Uint8Array, variant: string): Promise<void> {
    if (acc.kind !== ACC_MICROSOFT) {
      throw new Error('只有微软账户支持直接上传皮肤');
    }
    if (acc.accessToken.length === 0) {
      throw new Error('当前账户缺少访问令牌，请先在账户页刷新凭据');
    }
    const boundary: string = '----EMCL' + Date.now();
    const head: string = '--' + boundary + '\r\n' +
      'Content-Disposition: form-data; name="variant"\r\n\r\n' + variant + '\r\n' +
      '--' + boundary + '\r\n' +
      'Content-Disposition: form-data; name="file"; filename="skin.png"\r\n' +
      'Content-Type: image/png\r\n\r\n';
    const tail: string = '\r\n--' + boundary + '--\r\n';

    const headBytes: Uint8Array = Utf8.encode(head);
    const tailBytes: Uint8Array = Utf8.encode(tail);
    const body: Uint8Array = new Uint8Array(headBytes.length + bytes.length + tailBytes.length);
    body.set(headBytes, 0);
    body.set(bytes, headBytes.length);
    body.set(tailBytes, headBytes.length + bytes.length);

    const header: Record<string, string> = {};
    header['Content-Type'] = 'multipart/form-data; boundary=' + boundary;
    header['Authorization'] = 'Bearer ' + acc.accessToken;
    header['Accept'] = 'application/json';

    const req: http.HttpRequest = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.PUT,
        header: header,
        extraData: body.buffer,
        connectTimeout: 20000,
        readTimeout: 30000,
        expectDataType: http.HttpDataType.STRING
      };
      const resp: http.HttpResponse = await req.request(SKIN_API, options);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        let detail: string = '';
        if (typeof resp.result === 'string') {
          detail = resp.result.length > 200 ? resp.result.substring(0, 200) : resp.result;
        }
        if (resp.responseCode === 401) {
          throw new Error('登录状态已失效，请回到账户页刷新凭据后重试');
        }
        if (resp.responseCode === 400) {
          throw new Error('皮肤被服务器拒绝：' + detail);
        }
        throw new Error('上传失败，HTTP ' + resp.responseCode + (detail.length > 0 ? '：' + detail : ''));
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      if (err.code === 201) {
        throw new Error('网络不可用，请检查网络后重试');
      }
      throw new Error(err.message !== undefined ? err.message : '上传失败');
    } finally {
      req.destroy();
    }
  }

  /** 恢复默认皮肤（删除 Mojang 上已激活的皮肤） */
  static async resetMicrosoft(acc: Account): Promise<void> {
    if (acc.kind !== ACC_MICROSOFT) {
      throw new Error('只有微软账户支持该操作');
    }
    const header: Record<string, string> = {};
    header['Authorization'] = 'Bearer ' + acc.accessToken;
    header['Accept'] = 'application/json';
    const req: http.HttpRequest = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.DELETE,
        header: header,
        connectTimeout: 20000,
        readTimeout: 20000,
        expectDataType: http.HttpDataType.STRING
      };
      const resp: http.HttpResponse = await req.request(SKIN_API + '/active', options);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error('恢复默认皮肤失败，HTTP ' + resp.responseCode);
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      throw new Error(err.message !== undefined ? err.message : '恢复默认皮肤失败');
    } finally {
      req.destroy();
    }
  }
}
