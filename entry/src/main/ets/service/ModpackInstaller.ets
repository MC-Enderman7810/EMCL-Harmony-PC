import { fileIo as fs } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Settings, TASK_RUNNING, TASK_DONE, TASK_FAILED, VersionSummary } from '../model/Types';
import { Downloads } from './Downloads';
import { Sha1 } from './Sha1';
import { MinecraftService } from './MinecraftService';
import { VersionInstaller } from './VersionInstaller';
import { FabricInstaller } from './FabricInstaller';
import { Store } from './Store';

const TAG: string = 'EMCLModpack';
const DOMAIN: number = 0x0001;

export interface MrpackFile {
  path: string;
  hashes: Record<string, string>;
  downloads: string[];
  fileSize: number;
  env?: Record<string, string>;
}

export interface MrpackIndex {
  formatVersion: number;
  game: string;
  versionId: string;
  name: string;
  summary: string;
  files: MrpackFile[];
  /** minecraft / fabric-loader / quilt-loader / forge */
  dependencies: Record<string, string>;
}

/**
 * Modrinth 整合包（.mrpack）导入。
 *
 * 结构：zip 里是 modrinth.index.json + overrides/，index 描述要下载哪些文件。
 *
 * 安全：该格式历史上出过路径穿越问题（GO-2023-1543），
 * 因此 index 里的 path 与 overrides 里的相对路径都必须校验，
 * 拒绝 `..`、绝对路径与盘符，避免写到游戏目录之外。
 */
export class ModpackInstaller {
  static async importPack(context: common.UIAbilityContext, settings: Settings): Promise<string> {
    const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.mrpack', '.zip'];
    const uris: string[] = await docPicker.select(options);
    if (uris === undefined || uris === null || uris.length === 0) {
      return '';
    }

    const taskId: string = 'modpack_' + Date.now();
    const work: string = Store.getFilesDir() + '/cache/modpack';
    ModpackInstaller.removeTree(work);
    try {
      fs.mkdirSync(work, true);
    } catch (e) {
      throw new Error('无法创建临时目录');
    }

    try {
      Downloads.upsert(taskId, '导入整合包', '', work, 0, 0, TASK_RUNNING, '解压整合包');
      const zip: string = work + '/pack.mrpack';
      fs.copyFileSync(uris[0], zip);
      const unpack: string = work + '/unpacked';
      await zlib.decompressFile(zip, unpack);

      const indexPath: string = unpack + '/modrinth.index.json';
      if (!MinecraftService.exists(indexPath)) {
        throw new Error('不是有效的 Modrinth 整合包（缺少 modrinth.index.json）');
      }
      const index: MrpackIndex = JSON.parse(fs.readTextSync(indexPath)) as MrpackIndex;
      const mc: string = index.dependencies !== undefined && index.dependencies !== null
        ? index.dependencies['minecraft'] : '';
      if (mc === undefined || mc === null || mc.length === 0) {
        throw new Error('整合包没有声明 Minecraft 版本');
      }

      // 1) 基础版本必须存在，否则先装
      const baseJson: string = settings.gameDir + '/versions/' + mc + '/' + mc + '.json';
      if (!MinecraftService.exists(baseJson)) {
        Downloads.upsert(taskId, '安装 ' + mc, '', '', 0, 0, TASK_RUNNING, '基础版本缺失，先安装');
        const url: string = await ModpackInstaller.versionUrl(settings, mc);
        await VersionInstaller.install(mc, url, settings.gameDir);
      }

      // 2) 加载器
      let targetVersion: string = mc;
      const fabricVer: string = index.dependencies['fabric-loader'] !== undefined
        ? index.dependencies['fabric-loader'] : '';
      if (fabricVer.length > 0) {
        Downloads.upsert(taskId, '安装 Fabric ' + fabricVer, '', '', 0, 0, TASK_RUNNING, '安装加载器');
        const id: string = await FabricInstaller.install(mc, fabricVer, settings.gameDir);
        await VersionInstaller.fillLibraries(id, settings.gameDir);
        targetVersion = id;
      } else if (index.dependencies['forge'] !== undefined || index.dependencies['quilt-loader'] !== undefined) {
        throw new Error('该整合包使用 Forge / Quilt 加载器，当前版本暂不支持');
      }

      // 3) 文件
      const files: MrpackFile[] = index.files !== undefined && index.files !== null ? index.files : [];
      let failed: number = 0;
      for (let i = 0; i < files.length; i++) {
        const f: MrpackFile = files[i];
        const rel: string = ModpackInstaller.safeRelative(f.path);
        if (rel.length === 0) {
          hilog.warn(DOMAIN, TAG, 'skip unsafe path');
          failed++;
          continue;
        }
        const dest: string = settings.gameDir + '/' + rel;
        Downloads.upsert(taskId, index.name, '', dest, i, files.length, TASK_RUNNING,
          '下载 ' + (i + 1) + '/' + files.length + (failed > 0 ? '，失败 ' + failed : ''));
        if (MinecraftService.exists(dest) && f.hashes !== undefined && f.hashes['sha1'] !== undefined) {
          const ok: boolean = await Sha1.verify(dest, f.hashes['sha1']);
          if (ok) {
            continue;
          }
        }
        const cut: number = dest.lastIndexOf('/');
        if (cut > 0) {
          MinecraftService.ensureDir(dest.substring(0, cut));
        }
        if (f.downloads === undefined || f.downloads.length === 0) {
          failed++;
          continue;
        }
        try {
          await Downloads.downloadToFile(f.downloads[0], dest);
          if (f.hashes !== undefined && f.hashes['sha1'] !== undefined) {
            const ok: boolean = await Sha1.verify(dest, f.hashes['sha1']);
            if (!ok) {
              failed++;
            }
          }
        } catch (e) {
          failed++;
        }
      }

      // 4) overrides 覆盖文件
      const overrides: string = unpack + '/overrides';
      if (MinecraftService.exists(overrides)) {
        Downloads.upsert(taskId, index.name, '', settings.gameDir, files.length, files.length, TASK_RUNNING, '写入 overrides');
        ModpackInstaller.copyDir(overrides, settings.gameDir);
      }

      Downloads.upsert(taskId, index.name, '', settings.gameDir, files.length, files.length, TASK_DONE,
        '完成：' + files.length + ' 个文件' + (failed > 0 ? '，失败 ' + failed : '') + '；版本 ' + targetVersion);
      return index.name + ' 导入完成（' + targetVersion + '）' + (failed > 0 ? '，' + failed + ' 个文件失败' : '');
    } finally {
      ModpackInstaller.removeTree(work);
    }
  }

  /** 从版本清单里找某个版本的 JSON 地址 */
  private static async versionUrl(settings: Settings, mc: string): Promise<string> {
    const list: VersionSummary[] = await MinecraftService.fetchVersions(settings.downloadSource);
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === mc) {
        return list[i].url;
      }
    }
    throw new Error('版本清单里找不到 ' + mc);
  }

  /**
   * 校验整合包内的相对路径，拒绝越界写法。
   * 返回空串表示不安全，调用方应跳过。
   */
  static safeRelative(path: string): string {
    if (path === undefined || path === null || path.length === 0) {
      return '';
    }
    let p: string = path.replace(/\\/g, '/');
    if (p.startsWith('/')) {
      return '';
    }
    // 盘符
    if (p.length > 1 && p.charAt(1) === ':') {
      return '';
    }
    const segs: string[] = p.split('/');
    for (let i = 0; i < segs.length; i++) {
      if (segs[i] === '..') {
        return '';
      }
    }
    return p;
  }

  /** 递归复制目录（overrides 用） */
  private static copyDir(src: string, dst: string): void {
    try {
      if (!fs.accessSync(dst)) {
        fs.mkdirSync(dst, true);
      }
    } catch (e) {
      // 已存在
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(src);
    } catch (e) {
      return;
    }
    for (let i = 0; i < names.length; i++) {
      const s: string = src + '/' + names[i];
      const d: string = dst + '/' + names[i];
      let isDir: boolean = false;
      try {
        isDir = fs.statSync(s).isDirectory();
      } catch (e) {
        continue;
      }
      if (isDir) {
        ModpackInstaller.copyDir(s, d);
      } else {
        try {
          fs.copyFileSync(s, d);
        } catch (e) {
          hilog.warn(DOMAIN, TAG, 'copy failed');
        }
      }
    }
  }

  private static removeTree(path: string): void {
    try {
      if (!fs.accessSync(path)) {
        return;
      }
    } catch (e) {
      return;
    }
    try {
      const names: string[] = fs.listFileSync(path);
      for (let i = 0; i < names.length; i++) {
        const full: string = path + '/' + names[i];
        let isDir: boolean = false;
        try {
          isDir = fs.statSync(full).isDirectory();
        } catch (e) {
          continue;
        }
        if (isDir) {
          ModpackInstaller.removeTree(full);
        } else {
          try {
            fs.unlinkSync(full);
          } catch (e) {
            // 忽略
          }
        }
      }
      fs.rmdirSync(path);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'cleanup partial');
    }
  }
}
