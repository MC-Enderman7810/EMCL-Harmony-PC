import { MinecraftService } from './MinecraftService';
import { Downloads } from './Downloads';
import { Http, HttpResult } from './Http';
import { VersionMeta } from './VersionMeta';

/** Fabric Meta API 返回的加载器信息 */
export interface FabricLoaderInfo {
  version: string;
  stable: boolean;
  maven: string;
  build: number;
}

export interface FabricLoaderEntry {
  loader: FabricLoaderInfo;
}

const META_BASE: string = 'https://meta.fabricmc.net/v2';

/**
 * Fabric 加载器安装。
 *
 * 走 Fabric 官方 Meta API：
 *   GET /versions/loader/{mc}                      可选加载器列表
 *   GET /versions/loader/{mc}/{loader}/profile/json 可直接当版本 JSON 用
 *
 * profile JSON 自带 inheritsFrom，指向原版版本；库用 Maven 坐标而非 downloads，
 * 这两点分别由 VersionLoader 与 VersionMeta 负责处理。
 */
export class FabricInstaller {
  private static headers(): Record<string, string> {
    const h: Record<string, string> = {};
    h['Accept'] = 'application/json';
    h['User-Agent'] = 'EMCL/1.0.0 (HarmonyOS launcher)';
    return h;
  }

  static async listLoaders(mcVersion: string): Promise<FabricLoaderInfo[]> {
    const url: string = META_BASE + '/versions/loader/' + mcVersion;
    const res: HttpResult = await Http.get(url, FabricInstaller.headers());
    if (!res.ok) {
      throw new Error('获取 Fabric 加载器列表失败：' + res.error);
    }
    const arr: FabricLoaderEntry[] = JSON.parse(res.body) as FabricLoaderEntry[];
    if (arr === undefined || arr === null) {
      throw new Error('加载器列表格式异常');
    }
    const out: FabricLoaderInfo[] = [];
    for (let i = 0; i < arr.length; i++) {
      if (arr[i].loader !== undefined && arr[i].loader !== null) {
        out.push(arr[i].loader);
      }
    }
    return out;
  }

  /**
   * 安装最新稳定版 Fabric。
   * 返回新版本 id；已存在则直接复用（profile JSON 是幂等的）。
   */
  static async installStable(mcVersion: string, gameDir: string): Promise<string> {
    const loaders: FabricLoaderInfo[] = await FabricInstaller.listLoaders(mcVersion);
    let pick: FabricLoaderInfo | undefined = undefined;
    for (let i = 0; i < loaders.length; i++) {
      if (loaders[i].stable) {
        pick = loaders[i];
        break;
      }
    }
    if (pick === undefined && loaders.length > 0) {
      pick = loaders[0];
    }
    if (pick === undefined) {
      throw new Error('该版本没有可用的 Fabric 加载器');
    }
    return FabricInstaller.install(mcVersion, pick.version, gameDir);
  }

  static async install(mcVersion: string, loaderVersion: string, gameDir: string): Promise<string> {
    const url: string = META_BASE + '/versions/loader/' + mcVersion + '/' + loaderVersion + '/profile/json';
    const res: HttpResult = await Http.get(url, FabricInstaller.headers());
    if (!res.ok) {
      throw new Error('获取 Fabric 版本配置失败：' + res.error);
    }
    const id: string = VersionMeta.parse(res.body).id;
    if (id === undefined || id.length === 0) {
      throw new Error('Fabric 返回的版本配置缺少 id');
    }
    const dir: string = gameDir + '/versions/' + id;
    MinecraftService.ensureDir(dir);
    Downloads.writeText(dir + '/' + id + '.json', res.body);
    return id;
  }
}
