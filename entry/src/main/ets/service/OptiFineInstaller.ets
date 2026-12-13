import { fileIo as fs } from '@kit.CoreFileKit';
import { MinecraftService } from './MinecraftService';
import { Downloads } from './Downloads';
import { Http, HttpResult } from './Http';
import { ContentManager } from './ContentManager';
import { KIND_MOD } from '../model/ContentTypes';
import { TASK_RUNNING, TASK_DONE, TASK_FAILED } from '../model/Types';

const BMCL: string = 'https://bmclapi2.bangbang93.com/optifine/';

interface OptiFineEntry {
  filename?: string;
  type?: string;
  patch?: string;
  mcversion?: string;
}

/**
 * Forge + OptiFine 组合安装中的 OptiFine 部分。
 *
 * 和 Windows 发布版一致：Forge 负责生成可启动版本，OptiFine 只把官方安装 jar
 * 放进实例 mods 目录，由 Forge 侧加载；不会为 OptiFine 单独创建启动版本。
 * Fabric / Quilt + OptiFine 不支持，调用方会拒绝。
 */
export class OptiFineInstaller {
  private static headers(): Record<string, string> {
    const h: Record<string, string> = {};
    h['Accept'] = 'application/json';
    h['User-Agent'] = 'EMCL/1.0.0 (HarmonyOS launcher)';
    return h;
  }

  static async versions(mcVersion: string): Promise<string[]> {
    const url: string = BMCL + encodeURIComponent(mcVersion);
    const res: HttpResult = await Http.get(url, OptiFineInstaller.headers());
    if (!res.ok) {
      throw new Error('获取 OptiFine 版本失败：' + res.error);
    }
    const list: OptiFineEntry[] = JSON.parse(res.body) as OptiFineEntry[];
    const out: string[] = [];
    if (list === undefined || list === null) {
      return out;
    }
    for (let i = 0; i < list.length; i++) {
      const patch: string = list[i].patch !== undefined ? list[i].patch as string : '';
      const filename: string = list[i].filename !== undefined ? list[i].filename as string : '';
      if (patch.length > 0 && filename.indexOf('preview_') !== 0) {
        out.push(patch);
      }
    }
    return out;
  }

  /** 下载 OptiFine jar 到实例 mods；已存在则跳过 */
  static async ensureForgeMod(mcVersion: string, gameDir: string): Promise<string> {
    const patches: string[] = await OptiFineInstaller.versions(mcVersion);
    if (patches.length === 0) {
      throw new Error('没有适配 ' + mcVersion + ' 的 OptiFine 版本');
    }
    const patch: string = patches[0];
    const filename: string = 'OptiFine_' + mcVersion + '_' + patch + '.jar';
    const target: string = ContentManager.prepareTarget(KIND_MOD, gameDir, filename);
    if (MinecraftService.exists(target)) {
      return 'OptiFine 已存在：' + filename;
    }
    const taskId: string = 'optifine_' + mcVersion;
    const url: string = BMCL + encodeURIComponent(mcVersion) + '/HD_U/' + encodeURIComponent(patch);
    Downloads.upsert(taskId, 'OptiFine ' + patch, url, target, 0, 0, TASK_RUNNING, '下载 OptiFine');
    try {
      const bytes: number = await Downloads.downloadToFile(url, target);
      Downloads.upsert(taskId, 'OptiFine ' + patch, url, target, 1, 1, TASK_DONE,
        '已放入 mods，' + Math.round(bytes / 1024) + ' KB');
      return 'OptiFine 已放入 mods：' + filename;
    } catch (e) {
      const err: Error = e as Error;
      try {
        fs.unlinkSync(target);
      } catch (ignore) {
        // 忽略清理失败
      }
      Downloads.upsert(taskId, 'OptiFine ' + patch, url, target, 0, 0, TASK_FAILED, err.message);
      throw new Error('OptiFine 下载失败：' + err.message);
    }
  }
}
