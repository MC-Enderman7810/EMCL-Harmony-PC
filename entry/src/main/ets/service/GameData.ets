import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'EMCLGameData';
const DOMAIN: number = 0x0001;

/** 存档条目 */
export interface SaveEntry {
  name: string;
  path: string;
  sizeMb: number;
  modified: string;
}

/** 资源包条目（可以是 zip，也可以是解包后的目录） */
export interface PackEntry {
  name: string;
  path: string;
  isDir: boolean;
  sizeMb: number;
}

/**
 * 存档与资源包管理。
 *
 * 都是纯文件操作，不需要 JRE：
 *   {gameDir}/saves/{世界名}/level.dat
 *   {gameDir}/resourcepacks/{名字}.zip 或 目录
 */
export class GameData {
  static listSaves(gameDir: string): SaveEntry[] {
    const out: SaveEntry[] = [];
    const dir: string = gameDir + '/saves';
    if (!GameData.exists(dir)) {
      return out;
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (e) {
      return out;
    }
    for (let i = 0; i < names.length; i++) {
      const full: string = dir + '/' + names[i];
      if (!GameData.isDir(full)) {
        continue;
      }
      // 只认有 level.dat 的目录，避免把无关文件夹当存档
      if (!GameData.exists(full + '/level.dat')) {
        continue;
      }
      const entry: SaveEntry = {
        name: names[i],
        path: full,
        sizeMb: GameData.dirSizeMb(full),
        modified: GameData.modifiedOf(full + '/level.dat')
      };
      out.push(entry);
    }
    out.sort((a: SaveEntry, b: SaveEntry): number => b.modified.localeCompare(a.modified));
    return out;
  }

  static listResourcePacks(gameDir: string): PackEntry[] {
    const out: PackEntry[] = [];
    const dir: string = gameDir + '/resourcepacks';
    if (!GameData.exists(dir)) {
      return out;
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (e) {
      return out;
    }
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      const full: string = dir + '/' + name;
      const isDir: boolean = GameData.isDir(full);
      const lower: string = name.toLowerCase();
      if (!isDir && !lower.endsWith('.zip')) {
        continue;
      }
      let display: string = name;
      if (!isDir && lower.endsWith('.zip')) {
        display = name.substring(0, name.length - 4);
      }
      const entry: PackEntry = {
        name: display,
        path: full,
        isDir: isDir,
        sizeMb: isDir ? GameData.dirSizeMb(full) : GameData.fileSizeMb(full)
      };
      out.push(entry);
    }
    out.sort((a: PackEntry, b: PackEntry): number => a.name.localeCompare(b.name));
    return out;
  }

  /** 删除文件或目录（目录递归删） */
  static deletePath(path: string): boolean {
    try {
      if (!GameData.exists(path)) {
        return false;
      }
      if (GameData.isDir(path)) {
        GameData.removeTree(path);
        return !GameData.exists(path);
      }
      fs.unlinkSync(path);
      return true;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'delete failed');
      return false;
    }
  }

  /* ---------------- 内部工具 ---------------- */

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

  private static fileSizeMb(path: string): number {
    try {
      return Math.round(fs.statSync(path).size / 1024 / 1024 * 10) / 10;
    } catch (e) {
      return 0;
    }
  }

  /** 递归统计目录体积（MB，保留一位小数） */
  static dirSizeMb(path: string): number {
    let total: number = 0;
    try {
      const names: string[] = fs.listFileSync(path);
      for (let i = 0; i < names.length; i++) {
        const full: string = path + '/' + names[i];
        if (GameData.isDir(full)) {
          total += GameData.dirSizeMb(full);
        } else {
          try {
            total += fs.statSync(full).size;
          } catch (e) {
            // 忽略单个文件
          }
        }
      }
    } catch (e) {
      return 0;
    }
    return Math.round(total / 1024 / 1024 * 10) / 10;
  }

  private static modifiedOf(path: string): string {
    try {
      const st: fs.Stat = fs.statSync(path);
      const d: Date = new Date(st.mtime * 1000);
      return d.getFullYear() + '-' + GameData.pad(d.getMonth() + 1) + '-' + GameData.pad(d.getDate()) +
        ' ' + GameData.pad(d.getHours()) + ':' + GameData.pad(d.getMinutes());
    } catch (e) {
      return '';
    }
  }

  private static pad(n: number): string {
    return n < 10 ? '0' + n : '' + n;
  }

  private static removeTree(path: string): void {
    try {
      if (!GameData.isDir(path)) {
        fs.unlinkSync(path);
        return;
      }
      const names: string[] = fs.listFileSync(path);
      for (let i = 0; i < names.length; i++) {
        GameData.removeTree(path + '/' + names[i]);
      }
      fs.rmdirSync(path);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'removeTree partial');
    }
  }
}
