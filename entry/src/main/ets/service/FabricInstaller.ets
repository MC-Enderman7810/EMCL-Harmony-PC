import { MinecraftService } from './MinecraftService';
import { fileIo as fs } from '@kit.CoreFileKit';
import { Downloads } from './Downloads';
import { Http, HttpResult } from './Http';
import { VersionMeta } from './VersionMeta';
import { Modrinth } from './Modrinth';
import { ContentManager } from './ContentManager';
import { KIND_MOD, ModVersion, ModVersionFile } from '../model/ContentTypes';
import { TASK_RUNNING, TASK_DONE, TASK_FAILED } from '../model/Types';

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

  /**
   * Fabric API 与 Fabric 加载器配套。安装器只负责加载器，Fabric API 是独立模组，
   * 这里复用 Modrinth 拉取与 MC 版本 / fabric 匹配的主文件，并校验 CDN 域名。
   * 目标 mods 下已有 fabric-api jar（含禁用态）时直接跳过，避免重复下载。
   */
  static async ensureApi(mcVersion: string, gameDir: string): Promise<string> {
    const taskId: string = 'fabric-api_' + mcVersion;
    const existing: string = FabricInstaller.findApiMod(gameDir);
    if (existing.length > 0) {
      Downloads.upsert(taskId, 'Fabric API', '', gameDir + '/mods', 1, 1, TASK_DONE, 'Fabric API 已存在：' + existing);
      return 'Fabric API 已存在：' + existing;
    }
    Downloads.upsert(taskId, 'Fabric API', '', gameDir + '/mods', 0, 0, TASK_RUNNING, '查询 Fabric API');
    let versions: ModVersion[] = [];
    try {
      versions = await Modrinth.versions('fabric-api', mcVersion, 'fabric');
    } catch (e) {
      versions = [];
    }
    if (versions.length === 0) {
      versions = await Modrinth.versions('fabric-api', mcVersion, '');
    }
    if (versions.length === 0) {
      Downloads.upsert(taskId, 'Fabric API', '', gameDir + '/mods', 0, 0, TASK_FAILED, '没有适配该版本的 Fabric API');
      throw new Error('没有适配 ' + mcVersion + ' 的 Fabric API');
    }
    const file: ModVersionFile | undefined = Modrinth.pickFile(versions[0]);
    if (file === undefined) {
      Downloads.upsert(taskId, 'Fabric API', '', gameDir + '/mods', 0, 0, TASK_FAILED, 'Fabric API 没有可下载文件');
      throw new Error('Fabric API 没有可下载文件');
    }
    if (!Modrinth.isTrusted(file.url)) {
      Downloads.upsert(taskId, 'Fabric API', '', gameDir + '/mods', 0, 0, TASK_FAILED, '下载地址不在可信范围');
      throw new Error('Fabric API 下载地址不在可信范围，已拒绝');
    }
    const target: string = ContentManager.prepareTarget(KIND_MOD, gameDir, file.filename);
    Downloads.upsert(taskId, 'Fabric API', file.url, target, 0, 0, TASK_RUNNING, '下载 ' + file.filename);
    try {
      const bytes: number = await Downloads.downloadToFile(file.url, target);
      Downloads.upsert(taskId, 'Fabric API', file.url, target, 1, 1, TASK_DONE,
        '完成，' + Math.round(bytes / 1024) + ' KB');
      return 'Fabric API 已下载：' + file.filename;
    } catch (e) {
      const err: Error = e as Error;
      Downloads.upsert(taskId, 'Fabric API', file.url, target, 0, 0, TASK_FAILED, err.message);
      throw new Error('Fabric API 下载失败：' + err.message);
    }
  }

  private static findApiMod(gameDir: string): string {
    const mods: string = gameDir + '/mods';
    if (!MinecraftService.exists(mods)) {
      return '';
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(mods);
    } catch (e) {
      return '';
    }
    for (let i = 0; i < names.length; i++) {
      const lower: string = names[i].toLowerCase();
      if (lower.indexOf('fabric-api') >= 0 || lower.indexOf('fabric_api') >= 0) {
        if (lower.endsWith('.jar') || lower.endsWith('.jar.disabled')) {
          return names[i];
        }
      }
    }
    return '';
  }
}
