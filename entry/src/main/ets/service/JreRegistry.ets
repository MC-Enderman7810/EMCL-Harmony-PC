import { fileIo as fs } from '@kit.CoreFileKit';
import { Settings } from '../model/Types';
import { Store } from './Store';
import { NativeJre, JreProbeResult } from './NativeJre';

/** 一个已放置的 Java 运行时 */
export interface JavaRuntimeEntry {
  /** 运行时根目录 */
  dir: string;
  /** 展示名（目录名） */
  name: string;
  available: boolean;
  version: string;
  /** 主版本号，用于按版本匹配（8 / 17 / 21） */
  major: number;
  arch: string;
  error: string;
}

/**
 * 多 Java 运行时管理。
 *
 * 目录约定：
 *   files/java/{任意名字}/bin/java     推荐，可放多份
 *   files/jre/bin/java                 兼容早期的单运行时布局
 *
 * 选择顺序：
 *   1. 设置里手动指定的目录（settings.javaPath）
 *   2. 与目标版本所需 Java 主版本匹配的那一份
 *   3. 任意一份可用的
 */
export class JreRegistry {
  /** 多运行时根目录 */
  static root(): string {
    return Store.getFilesDir() + '/java';
  }

  /** 扫描所有候选运行时（含早期的 files/jre） */
  static scan(): JavaRuntimeEntry[] {
    const out: JavaRuntimeEntry[] = [];
    const root: string = JreRegistry.root();
    if (JreRegistry.isDir(root)) {
      let names: string[] = [];
      try {
        names = fs.listFileSync(root);
      } catch (e) {
        names = [];
      }
      for (let i = 0; i < names.length; i++) {
        const dir: string = root + '/' + names[i];
        if (!JreRegistry.isDir(dir)) {
          continue;
        }
        out.push(JreRegistry.inspect(dir, names[i]));
      }
    }
    // 早期布局：files/jre 直接就是运行时根
    const legacy: string = NativeJre.dir();
    if (JreRegistry.isDir(legacy) && JreRegistry.exists(legacy + '/bin/java')) {
      out.push(JreRegistry.inspect(legacy, 'jre（旧布局）'));
    }
    return out;
  }

  private static inspect(dir: string, name: string): JavaRuntimeEntry {
    const p: JreProbeResult = NativeJre.probeAt(dir);
    const entry: JavaRuntimeEntry = {
      dir: dir,
      name: name,
      available: p.found,
      version: p.version,
      major: JreRegistry.majorOf(p.version),
      arch: p.arch,
      error: p.error
    };
    return entry;
  }

  /** 从 "17.0.5" / "1.8.0_392" / "21" 里取主版本号 */
  static majorOf(version: string): number {
    if (version === undefined || version === null || version.length === 0) {
      return 0;
    }
    const parts: string[] = version.split('.');
    if (parts.length === 0) {
      return 0;
    }
    let first: number = parseInt(parts[0], 10);
    if (isNaN(first)) {
      return 0;
    }
    // 1.8.0_392 这种旧式命名，主版本是第二段
    if (first === 1 && parts.length >= 2) {
      const second: number = parseInt(parts[1], 10);
      return isNaN(second) ? 1 : second;
    }
    return first;
  }

  /**
   * 选出该用哪一份。
   * requiredMajor 为 0 表示不限定。
   */
  static resolve(settings: Settings, requiredMajor: number): JavaRuntimeEntry | undefined {
    const all: JavaRuntimeEntry[] = JreRegistry.scan();
    const usable: JavaRuntimeEntry[] = [];
    for (let i = 0; i < all.length; i++) {
      if (all[i].available) {
        usable.push(all[i]);
      }
    }

    // 1) 用户手动指定
    const manual: string = settings.javaPath;
    if (manual !== undefined && manual !== null && manual.length > 0) {
      for (let i = 0; i < usable.length; i++) {
        if (usable[i].dir === manual || usable[i].dir === manual + '/') {
          return usable[i];
        }
      }
    }
    // 2) 主版本匹配
    if (requiredMajor > 0) {
      for (let i = 0; i < usable.length; i++) {
        if (usable[i].major === requiredMajor) {
          return usable[i];
        }
      }
    }
    // 3) 任意可用
    return usable.length > 0 ? usable[0] : undefined;
  }

  /** 安装目标目录：解压到 files/java/{name} */
  static installTarget(name: string): string {
    return JreRegistry.root() + '/' + name;
  }

  private static exists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (e) {
      return false;
    }
  }

  private static isDir(path: string): boolean {
    try {
      return fs.statSync(path).isDirectory();
    } catch (e) {
      return false;
    }
  }
}
