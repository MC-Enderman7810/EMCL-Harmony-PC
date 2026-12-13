/**
 * 手写 UTF-8 编码器。
 * 不用 util.TextEncoder 是为了避开不同 API 版本间构造方式的差异，
 * 保证离线 UUID 算法在任何 API 级别下行为一致。
 */
export class Utf8 {
  static encode(text: string): Uint8Array {
    const out: number[] = [];
    for (let i = 0; i < text.length; i++) {
      let cp: number = text.charCodeAt(i);
      // 处理代理对（emoji 等补充平面字符）
      if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < text.length) {
        const low: number = text.charCodeAt(i + 1);
        if (low >= 0xDC00 && low <= 0xDFFF) {
          cp = ((cp - 0xD800) << 10) + (low - 0xDC00) + 0x10000;
          i++;
        }
      }
      if (cp < 0x80) {
        out.push(cp);
      } else if (cp < 0x800) {
        out.push(0xC0 | (cp >> 6));
        out.push(0x80 | (cp & 0x3F));
      } else if (cp < 0x10000) {
        out.push(0xE0 | (cp >> 12));
        out.push(0x80 | ((cp >> 6) & 0x3F));
        out.push(0x80 | (cp & 0x3F));
      } else {
        out.push(0xF0 | (cp >> 18));
        out.push(0x80 | ((cp >> 12) & 0x3F));
        out.push(0x80 | ((cp >> 6) & 0x3F));
        out.push(0x80 | (cp & 0x3F));
      }
    }
    const buf: Uint8Array = new Uint8Array(out.length);
    for (let i = 0; i < out.length; i++) {
      buf[i] = out[i];
    }
    return buf;
  }
}

/** 字节数组转小写十六进制字符串 */
export function toHex(bytes: Uint8Array): string {
  const digits: string = '0123456789abcdef';
  let s: string = '';
  for (let i = 0; i < bytes.length; i++) {
    s += digits.charAt((bytes[i] >> 4) & 0xF);
    s += digits.charAt(bytes[i] & 0xF);
  }
  return s;
}

/** 把 32 位无横线 uuid 变成 8-4-4-4-12 形式 */
export function formatUuid(raw: string): string {
  const s: string = raw.replace(/-/g, '');
  if (s.length !== 32) {
    return raw;
  }
  return s.substring(0, 8) + '-' + s.substring(8, 12) + '-' + s.substring(12, 16) +
    '-' + s.substring(16, 20) + '-' + s.substring(20, 32);
}
