import { Settings } from '../model/Types';

/**
 * JVM 参数的唯一来源。
 *
 * 为什么集中在一处：启动命令（复制到 PC 的字符串）、原生进程内 VM 的
 * JavaVMOption 数组、界面上的「当前生效参数」三者必须完全一致，
 * 否则用户看到一套、跑起来另一套，是最难查的坑。
 */

export const GC_FOLLOW: string = '';
export const GC_G1: string = 'g1';
export const GC_SERIAL: string = 'serial';
export const GC_PARALLEL: string = 'parallel';
export const GC_ZGC: string = 'zgc';

export interface GcChoice {
  id: string;
  name: string;
  flag: string;
  note: string;
}

export class JvmOptions {
  /** 可选的垃圾回收器 */
  static choices(): GcChoice[] {
    const out: GcChoice[] = [
      { id: GC_G1, name: 'G1', flag: '-XX:+UseG1GC', note: 'Java 9+ 默认，停顿可控，通用首选' },
      { id: GC_SERIAL, name: 'Serial', flag: '-XX:+UseSerialGC', note: '内存占用最小，小内存设备更稳' },
      { id: GC_PARALLEL, name: 'Parallel', flag: '-XX:+UseParallelGC', note: '吞吐优先，启动快、停顿长' },
      { id: GC_ZGC, name: 'ZGC', flag: '-XX:+UseZGC', note: '低延迟，需 JDK 17+ 且内存充足' },
      { id: GC_FOLLOW, name: '默认', flag: '', note: '不指定，交给这份 JRE 自己决定' }
    ];
    return out;
  }

  static flagOf(id: string): string {
    if (id === undefined || id === null) {
      return '';
    }
    const list: GcChoice[] = JvmOptions.choices();
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === id) {
        return list[i].flag;
      }
    }
    return '';
  }

  static nameOf(id: string): string {
    const list: GcChoice[] = JvmOptions.choices();
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === id) {
        return list[i].name;
      }
    }
    return '默认';
  }

  /**
   * 拆分自定义参数，支持双引号包裹含空格的路径：
   *   -Dfoo="a b" -Xmx2G  ->  ['-Dfoo=a b', '-Xmx2G']
   */
  static splitArgs(raw: string): string[] {
    const out: string[] = [];
    if (raw === undefined || raw === null || raw.length === 0) {
      return out;
    }
    let cur: string = '';
    let inQuote: boolean = false;
    for (let i = 0; i < raw.length; i++) {
      const c: string = raw.charAt(i);
      if (c === '"') {
        inQuote = !inQuote;
        continue;
      }
      const isSpace: boolean = c === ' ' || c === '\t' || c === '\n' || c === '\r';
      if (isSpace && !inQuote) {
        if (cur.length > 0) {
          out.push(cur);
          cur = '';
        }
        continue;
      }
      cur += c;
    }
    if (cur.length > 0) {
      out.push(cur);
    }
    return out;
  }

  private static clampMemory(value: number, low: number, high: number): number {
    let v: number = value;
    if (v === undefined || v === null || isNaN(v)) {
      v = low;
    }
    v = Math.round(v);
    if (v < low) {
      v = low;
    }
    if (v > high) {
      v = high;
    }
    return v;
  }

  /**
   * 装配 JVM 参数（不含 -cp，也不含任何游戏参数）。
   * 顺序：内存 → GC → 用户自定义（用户的自定义放最后，因此可以覆盖内存设置）
   */
  static build(s: Settings): string[] {
    const out: string[] = [];
    const max: number = JvmOptions.clampMemory(s.maxMemoryMb, 256, 16384);
    let min: number = JvmOptions.clampMemory(s.minMemoryMb, 128, 16384);
    if (min > max) {
      min = max;
    }
    out.push('-Xms' + min + 'm');
    out.push('-Xmx' + max + 'm');
    const flag: string = JvmOptions.flagOf(s.jvmGc);
    if (flag.length > 0) {
      out.push(flag);
    }
    const extra: string[] = JvmOptions.splitArgs(s.jvmArgs);
    for (let i = 0; i < extra.length; i++) {
      out.push(extra[i]);
    }
    return out;
  }

  /** 一行展示用 */
  static buildText(s: Settings): string {
    return JvmOptions.build(s).join(' ');
  }

  /** 通用推荐参数（PCL 风格）：G1 + 关闭自适应堆 + 保留完整堆栈 + UTF-8 */
  static recommend(): string {
    return '-XX:+UseG1GC -XX:-UseAdaptiveSizePolicy -XX:-OmitStackTraceInFastThrow -Dfile.encoding=UTF-8';
  }

  /**
   * 参数体检：返回给人看的警告，空数组表示没发现问题。
   * deviceMemMb 传 0 表示未知，跳过内存上限检查。
   */
  static warnings(s: Settings, deviceMemMb: number): string[] {
    const out: string[] = [];
    if (s.minMemoryMb > s.maxMemoryMb) {
      out.push('最小内存大于最大内存，实际会按最大内存收敛');
    }
    if (deviceMemMb > 0) {
      const limit: number = Math.round(deviceMemMb * 0.75);
      if (s.maxMemoryMb > limit) {
        out.push('最大内存 ' + s.maxMemoryMb + ' MB 已超过建议上限 ' + limit +
          ' MB（设备共 ' + deviceMemMb + ' MB），容易在加载时被系统杀掉');
      }
    }
    const extra: string[] = JvmOptions.splitArgs(s.jvmArgs);
    let hasXmx: boolean = false;
    let hasXms: boolean = false;
    let hasCp: boolean = false;
    for (let i = 0; i < extra.length; i++) {
      const a: string = extra[i];
      if (a.indexOf('-Xmx') === 0) {
        hasXmx = true;
      } else if (a.indexOf('-Xms') === 0) {
        hasXms = true;
      } else if (a === '-cp' || a === '-classpath' || a.indexOf('-jar') === 0 ||
        a.indexOf('-javaagent') === 0) {
        hasCp = true;
      }
    }
    if (hasXmx || hasXms) {
      out.push('自定义参数里又有 -Xmx/-Xms，会覆盖上面的内存设置');
    }
    if (hasCp) {
      out.push('自定义参数里出现了 -cp / -jar / -javaagent，启动器会自己装配类路径，重复容易出错');
    }
    if (s.jvmGc === GC_ZGC) {
      out.push('ZGC 需要 JDK 17 以上；Java 8 的 JRE 会因此起不来');
    }
    return out;
  }
}
