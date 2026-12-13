import { fileIo as fs } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Downloads } from './Downloads';
import { Http, HttpResult } from './Http';
import { MinecraftService } from './MinecraftService';
import { VersionInstaller } from './VersionInstaller';
import { VersionMeta, VersionFull } from './VersionMeta';
import { Store } from './Store';
import { TASK_RUNNING, TASK_DONE, TASK_FAILED } from '../model/Types';

const TAG: string = 'EMCLNeoForge';
const DOMAIN: number = 0x0001;
const LIST_API: string = 'https://maven.neoforged.net/api/maven/versions/releases/net/neoforged/neoforge';
const MAVEN_REL: string = 'https://maven.neoforged.net/releases/net/neoforged/neoforge/';

/** NeoForge 安装结果 */
export interface NeoForgeInstallResult {
  ok: boolean;
  versionId: string;
  /** complete / partial / failed */
  status: string;
  message: string;
}

interface NeoListJson {
  versions: string[];
}

/**
 * NeoForge 安装。
 *
 * NeoForge 的版本号跟 Minecraft 版本有固定对应：1.21.1 → 21.1.x，1.20.4 → 20.4.x，
 * 即去掉前导的 "1."，取次版本号作为主段。
 *
 * 安装器结构与现代 Forge 一致：version.json + install_profile.json（带 processors）。
 * 因此和 Forge 现代版一样，processor 需要 JVM——
 * 这里做的是「把版本、库、内置 maven 全部就位」，并如实报告还差 processor。
 */
export class NeoForgeInstaller {
  private static headers(): Record<string, string> {
    const h: Record<string, string> = {};
    h['Accept'] = 'application/json';
    h['User-Agent'] = 'EMCL/1.0.0 (HarmonyOS launcher)';
    return h;
  }

  /** 1.21.1 → "21.1."，1.21 → "21.0."，1.20.4 → "20.4." */
  static versionPrefix(mc: string): string {
    if (mc === undefined || mc === null || mc.length === 0) {
      return '';
    }
    const parts: string[] = mc.split('.');
    if (parts.length >= 2 && parts[0] === '1') {
      const major: string = parts[1];
      const minor: string = parts.length >= 3 ? parts[2] : '0';
      return major + '.' + minor + '.';
    }
    // 少数版本形如 26.1
    return mc + '.';
  }

  /** 拉取该 Minecraft 版本可用的 NeoForge 版本（升序，末尾最新） */
  static async listVersions(mc: string): Promise<string[]> {
    const res: HttpResult = await Http.get(LIST_API, NeoForgeInstaller.headers());
    if (!res.ok) {
      throw new Error('无法获取 NeoForge 版本列表：' + res.error +
        '。可以稍后重试，或直接指定版本号安装。');
    }
    const json: NeoListJson = JSON.parse(res.body) as NeoListJson;
    const all: string[] = json.versions !== undefined && json.versions !== null ? json.versions : [];
    const prefix: string = NeoForgeInstaller.versionPrefix(mc);
    const out: string[] = [];
    for (let i = 0; i < all.length; i++) {
      if (all[i].indexOf(prefix) === 0) {
        out.push(all[i]);
      }
    }
    if (out.length === 0) {
      throw new Error('NeoForge 没有适配 Minecraft ' + mc + ' 的版本（匹配前缀 ' + prefix + '）');
    }
    return out;
  }

  /** 自动选最新版并安装 */
  static async install(mc: string, gameDir: string): Promise<NeoForgeInstallResult> {
    const list: string[] = await NeoForgeInstaller.listVersions(mc);
    const ver: string = list[list.length - 1];
    return NeoForgeInstaller.installVersion(mc, ver, gameDir);
  }

  static async installVersion(mc: string, ver: string, gameDir: string): Promise<NeoForgeInstallResult> {
    const taskId: string = 'neoforge_' + mc + '_' + ver;
    const work: string = Store.getFilesDir() + '/cache/neoforge';
    NeoForgeInstaller.removeTree(work);
    try {
      fs.mkdirSync(work, true);
    } catch (e) {
      // 忽略
    }

    try {
      Downloads.upsert(taskId, 'NeoForge ' + ver, '', work, 0, 0, TASK_RUNNING, '下载安装器');
      const installer: string = work + '/installer.jar';
      const url: string = MAVEN_REL + ver + '/neoforge-' + ver + '-installer.jar';
      try {
        await Downloads.downloadToFile(url, installer);
      } catch (e) {
        const err: Error = e as Error;
        Downloads.upsert(taskId, 'NeoForge ' + ver, '', work, 0, 0, TASK_FAILED, '安装器下载失败');
        return NeoForgeInstaller.fail('安装器下载失败（' + ver + '）：' + err.message);
      }

      Downloads.upsert(taskId, 'NeoForge ' + ver, '', work, 0, 0, TASK_RUNNING, '解包安装器');
      const unpack: string = work + '/unpacked';
      await zlib.decompressFile(installer, unpack);

      const versionJsonPath: string = unpack + '/version.json';
      if (!MinecraftService.exists(versionJsonPath)) {
        Downloads.upsert(taskId, 'NeoForge ' + ver, '', work, 0, 0, TASK_FAILED, '安装器缺少 version.json');
        return NeoForgeInstaller.fail('安装器结构异常（缺少 version.json）');
      }
      const versionText: string = fs.readTextSync(versionJsonPath);
      const v: VersionFull = VersionMeta.parse(versionText);
      const id: string = v.id !== undefined && v.id.length > 0 ? v.id : ('neoforge-' + ver);
      const dir: string = gameDir + '/versions/' + id;
      MinecraftService.ensureDir(dir);
      Downloads.writeText(dir + '/' + id + '.json', versionText);

      // 安装器可能自带 maven/ 里的 loader jar
      const bundled: string = unpack + '/maven';
      if (MinecraftService.exists(bundled)) {
        Downloads.upsert(taskId, 'NeoForge ' + ver, '', dir, 0, 0, TASK_RUNNING, '释放内置库');
        NeoForgeInstaller.copyDir(bundled, gameDir + '/libraries');
      }

      Downloads.upsert(taskId, 'NeoForge ' + ver, '', dir, 0, 0, TASK_RUNNING, '补齐库文件');
      await VersionInstaller.fillLibraries(id, gameDir);

      // processor 数量决定是否完整
      let procCount: number = 0;
      const profilePath: string = unpack + '/install_profile.json';
      if (MinecraftService.exists(profilePath)) {
        try {
          const profile: Record<string, object> = JSON.parse(fs.readTextSync(profilePath)) as Record<string, object>;
          const procs = profile['processors'];
          if (procs !== undefined && procs !== null) {
            procCount = (procs as object[]).length;
          }
        } catch (e) {
          procCount = 0;
        }
      }

      if (procCount === 0) {
        Downloads.upsert(taskId, 'NeoForge ' + ver, '', dir, 1, 1, TASK_DONE, '完成（无需 processor）');
        const ok: NeoForgeInstallResult = {
          ok: true, versionId: id, status: 'complete',
          message: '已安装 ' + id + '（该版本不需要运行 processor）'
        };
        return ok;
      }

      Downloads.upsert(taskId, 'NeoForge ' + ver, '', dir, 1, 1, TASK_FAILED,
        '已就位版本与库，' + procCount + ' 个 processor 需要 JVM');
      const partial: NeoForgeInstallResult = {
        ok: false, versionId: id, status: 'partial',
        message: '已写入 ' + id + ' 的版本 JSON、内置库与全部依赖。' +
          '但该版本有 ' + procCount + ' 个 processor（重映射、打补丁），必须由 JVM 执行；' +
          '当前没有可用的 Java 运行时，所以还不能直接启动。'
      };
      return partial;
    } catch (e) {
      const err: Error = e as Error;
      hilog.error(DOMAIN, TAG, 'neoforge install failed: %{public}s', err.message);
      Downloads.upsert(taskId, 'NeoForge ' + ver, '', work, 0, 0, TASK_FAILED, err.message);
      return NeoForgeInstaller.fail(err.message);
    } finally {
      NeoForgeInstaller.removeTree(work);
    }
  }

  private static fail(msg: string): NeoForgeInstallResult {
    const r: NeoForgeInstallResult = { ok: false, versionId: '', status: 'failed', message: msg };
    return r;
  }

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
        NeoForgeInstaller.copyDir(s, d);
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
          NeoForgeInstaller.removeTree(full);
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
