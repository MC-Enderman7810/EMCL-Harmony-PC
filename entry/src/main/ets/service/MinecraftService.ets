import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ManifestJson, VersionSummary, InstalledVersion } from '../model/Types';
import { Http, HttpResult } from './Http';

const TAG: string = 'EMCLMc';
const DOMAIN: number = 0x0001;

const MANIFEST_MOJANG: string = 'https://piston-meta.mojang.com/mc/game/version_manifest_v2.json';
const MANIFEST_BMCLAPI: string = 'https://bmclapi2.bangbang93.com/mc/game/version_manifest_v2.json';

/**
 * 版本清单与本地版本管理。
 * 下载源切到 BMCLAPI 是为了国内网络环境下能拉到清单。
 */
export class MinecraftService {
  static manifestUrl(source: string): string {
    return source === 'mojang' ? MANIFEST_MOJANG : MANIFEST_BMCLAPI;
  }

  /** 拉取全部版本列表（含正式版与快照） */
  static async fetchVersions(source: string): Promise<VersionSummary[]> {
    const h: Record<string, string> = {};
    h['Accept'] = 'application/json';
    const res: HttpResult = await Http.get(MinecraftService.manifestUrl(source), h);
    if (!res.ok) {
      throw new Error('获取版本清单失败：' + res.error);
    }
    const json: ManifestJson = JSON.parse(res.body) as ManifestJson;
    if (json.versions === undefined || json.versions === null) {
      throw new Error('版本清单格式异常');
    }
    return json.versions;
  }

  /**
   * 扫描游戏目录下已安装的版本。
   * 约定与官方启动器一致：{gameDir}/versions/{id}/{id}.json
   */
  static scanInstalled(gameDir: string): InstalledVersion[] {
    const out: InstalledVersion[] = [];
    const versionsDir: string = gameDir + '/versions';
    if (!MinecraftService.exists(versionsDir)) {
      return out;
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(versionsDir);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'list versions dir failed');
      return out;
    }
    for (let i = 0; i < names.length; i++) {
      const id: string = names[i];
      const jsonPath: string = versionsDir + '/' + id + '/' + id + '.json';
      if (!MinecraftService.exists(jsonPath)) {
        continue;
      }
      const v: InstalledVersion = {
        id: id,
        dir: versionsDir + '/' + id,
        loader: MinecraftService.detectLoader(id),
        lastPlayed: 0
      };
      out.push(v);
    }
    // 版本号倒序，让新版本排在前面
    out.sort((a: InstalledVersion, b: InstalledVersion): number => {
      return b.id.localeCompare(a.id);
    });
    return out;
  }

  /** 从版本名猜加载器，只做展示用途 */
  static detectLoader(id: string): string {
    const lower: string = id.toLowerCase();
    if (lower.indexOf('neoforge') >= 0) {
      return 'NeoForge';
    }
    if (lower.indexOf('forge') >= 0) {
      return 'Forge';
    }
    if (lower.indexOf('fabric') >= 0) {
      return 'Fabric';
    }
    if (lower.indexOf('quilt') >= 0) {
      return 'Quilt';
    }
    return '原版';
  }

  /** 确保目录存在 */
  static ensureDir(path: string): boolean {
    try {
      if (MinecraftService.exists(path)) {
        return true;
      }
      fs.mkdirSync(path, true);
      return true;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'mkdir %{public}s failed', path);
      return false;
    }
  }

  static exists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (e) {
      return false;
    }
  }

  /** 统计目录占用空间（MB），失败返回 0 */
  static dirSizeMb(path: string): number {
    if (!MinecraftService.exists(path)) {
      return 0;
    }
    let total: number = 0;
    try {
      const stack: string[] = [path];
      while (stack.length > 0) {
        const cur: string = stack.pop() as string;
        const names: string[] = fs.listFileSync(cur);
        for (let i = 0; i < names.length; i++) {
          const full: string = cur + '/' + names[i];
          const st: fs.Stat = fs.statSync(full);
          if (st.isDirectory()) {
            stack.push(full);
          } else {
            total += st.size;
          }
        }
      }
    } catch (e) {
      return 0;
    }
    return Math.round(total / 1024 / 1024);
  }
}
