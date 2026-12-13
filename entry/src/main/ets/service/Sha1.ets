import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'EMCLSha1';
const DOMAIN: number = 0x0001;
const CHUNK: number = 256 * 1024;

/** SHA-1 摘要，用于校验下载的文件与 Mojang 清单一致 */
export class Sha1 {
  static async ofBytes(data: Uint8Array): Promise<string> {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA1');
    const blob: cryptoFramework.DataBlob = { data: data };
    await md.update(blob);
    const out: cryptoFramework.DataBlob = await md.digest();
    return Sha1.toHex(out.data);
  }

  /** 分块读文件算摘要，避免把几百 MB 的 jar 一次性读进内存 */
  static async ofFile(path: string): Promise<string> {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA1');
    let file: fs.File | undefined = undefined;
    try {
      file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const size: number = fs.statSync(path).size;
      let offset: number = 0;
      while (offset < size) {
        const len: number = Math.min(CHUNK, size - offset);
        const buf: ArrayBuffer = new ArrayBuffer(len);
        const n: number = fs.readSync(file.fd, buf, { offset: offset, length: len });
        if (n <= 0) {
          break;
        }
        const view: Uint8Array = new Uint8Array(buf, 0, n);
        const blob: cryptoFramework.DataBlob = { data: view };
        await md.update(blob);
        offset += n;
      }
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'hash failed');
      return '';
    } finally {
      if (file !== undefined) {
        fs.closeSync(file);
      }
    }
    const out: cryptoFramework.DataBlob = await md.digest();
    return Sha1.toHex(out.data);
  }

  /** 校验文件摘要是否与期望一致；文件不存在直接判定失败 */
  static async verify(path: string, expected: string): Promise<boolean> {
    if (expected.length === 0) {
      return false;
    }
    const actual: string = await Sha1.ofFile(path);
    return actual.length > 0 && actual.toLowerCase() === expected.toLowerCase();
  }

  private static toHex(bytes: Uint8Array): string {
    const digits: string = '0123456789abcdef';
    let s: string = '';
    for (let i = 0; i < bytes.length; i++) {
      s += digits.charAt((bytes[i] >> 4) & 0xF);
      s += digits.charAt(bytes[i] & 0xF);
    }
    return s;
  }
}
