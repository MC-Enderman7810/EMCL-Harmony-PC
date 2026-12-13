import { fileIo as fs } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Downloads } from './Downloads';
import { Http, HttpResult } from './Http';
import { MinecraftService } from './MinecraftService';
import { VersionInstaller } from './VersionInstaller';
import { VersionMeta, Library, VersionFull } from './VersionMeta';
import { Store } from './Store';
import { TASK_RUNNING, TASK_DONE, TASK_FAILED } from '../model/Types';

const TAG: string = 'EMCLForge';
const DOMAIN: number = 0x0001;
const PROMOS: string = 'https://files.minecraftforge.net/net/minecraftforge/forge/promotions_slim.json';
const MAVEN: string = 'https://maven.minecraftforge.net/net/minecraftforge/forge/';

/** Forge 版本信息 */
export interface ForgeVersionInfo {
  mc: string;
  recommended: string;
  latest: string;
}

/** 安装结果，status 说明到底走到哪一步 */
export interface ForgeInstallResult {
  /** 是否得到可直接启动的版本 */
  ok: boolean;
  versionId: string;
  /** complete / partial / failed */
  status: string;
  message: string;
}

/** install_profile.json 的最小结构 */
interface InstallProfile {
  spec?: number;
  version?: string;
  path?: string;
  minecraft?: string;
  versionInfo?: VersionFull;
  processors?: (string | object)[];
  data?: Record<string, Record<string, string>>;
}

/**
 * Forge 安装。
 *
 * 两条路，能力差异必须讲清楚：
 *
 * A. 旧版 Forge（约 1.12.2 及更早）
 *    install_profile.json 里带 versionInfo（完整版本 JSON），库（含 universal jar）
 *    都在 maven 上直接可取。**不需要运行任何 Java 程序**，因此可以在这里完整装好。
 *
 * B. 现代 Forge（1.13+）
 *    版本 JSON 在 jar 内的 version.json，可以取出并写入；但它的 install_profile.json
 *    带有 processors（srg 重映射、打补丁、切割 jar），这些是 Java 程序，
 *    必须由 JVM 执行。没有 JVM 就只能做到「版本与库就位，差 processor 产物」，
 *    这里会如实标记为 partial，而不是假装装好了。
 */
export class ForgeInstaller {
  private static headers(): Record<string, string> {
    const h: Record<string, string> = {};
    h['Accept'] = 'application/json';
    h['User-Agent'] = 'EMCL/1.0.0 (HarmonyOS launcher)';
    return h;
  }

  /** 查询该 Minecraft 版本的 Forge 推荐版与最新版 */
  static async listVersions(mc: string): Promise<ForgeVersionInfo> {
    const res: HttpResult = await Http.get(PROMOS, ForgeInstaller.headers());
    if (!res.ok) {
      throw new Error('获取 Forge 版本列表失败：' + res.error);
    }
    const json: Record<string, string> = JSON.parse(res.body)['promos'] as Record<string, string>;
    const rec: string = json[mc + '-recommended'] !== undefined ? json[mc + '-recommended'] : '';
    const latest: string = json[mc + '-latest'] !== undefined ? json[mc + '-latest'] : '';
    const info: ForgeVersionInfo = { mc: mc, recommended: rec, latest: latest };
    if (rec.length === 0 && latest.length === 0) {
      throw new Error('该版本没有可用的 Forge（' + mc + '）');
    }
    return info;
  }

  /** 安装：优先推荐版，没有则最新版 */
  static async install(mc: string, gameDir: string): Promise<ForgeInstallResult> {
    const info: ForgeVersionInfo = await ForgeInstaller.listVersions(mc);
    const ver: string = info.recommended.length > 0 ? info.recommended : info.latest;
    return ForgeInstaller.installVersion(mc, ver, gameDir);
  }

  static async installVersion(mc: string, ver: string, gameDir: string): Promise<ForgeInstallResult> {
    const taskId: string = 'forge_' + mc + '_' + ver;
    const work: string = Store.getFilesDir() + '/cache/forge';
    ForgeInstaller.removeTree(work);
    try {
      fs.mkdirSync(work, true);
    } catch (e) {
      // 忽略
    }

    try {
      Downloads.upsert(taskId, 'Forge ' + ver, '', work, 0, 0, TASK_RUNNING, '下载安装器');
      const installer: string = work + '/forge-installer.jar';
      const ok: boolean = await ForgeInstaller.downloadInstaller(mc, ver, installer);
      if (!ok) {
        Downloads.upsert(taskId, 'Forge ' + ver, '', work, 0, 0, TASK_FAILED, '安装器下载失败');
        return ForgeInstaller.fail('安装器下载失败：找不到 ' + mc + '-' + ver + ' 的 forge installer');
      }

      Downloads.upsert(taskId, 'Forge ' + ver, '', work, 0, 0, TASK_RUNNING, '解包安装器');
      const unpack: string = work + '/unpacked';
      await zlib.decompressFile(installer, unpack);

      const profilePath: string = unpack + '/install_profile.json';
      if (!MinecraftService.exists(profilePath)) {
        Downloads.upsert(taskId, 'Forge ' + ver, '', work, 0, 0, TASK_FAILED, '安装器缺少 install_profile.json');
        return ForgeInstaller.fail('安装器结构异常（缺少 install_profile.json）');
      }
      const profile: InstallProfile = JSON.parse(fs.readTextSync(profilePath)) as InstallProfile;

      // ---- 路线 A：旧版，versionInfo 自带完整版本 JSON ----
      if (profile.versionInfo !== undefined && profile.versionInfo !== null) {
        const v: VersionFull = profile.versionInfo;
        const id: string = v.id !== undefined && v.id.length > 0 ? v.id : ('forge-' + mc + '-' + ver);
        const dir: string = gameDir + '/versions/' + id;
        MinecraftService.ensureDir(dir);
        Downloads.writeText(dir + '/' + id + '.json', JSON.stringify(v));

        Downloads.upsert(taskId, 'Forge ' + ver, '', dir, 0, 0, TASK_RUNNING, '补齐库文件');
        await VersionInstaller.fillLibraries(id, gameDir);

        Downloads.upsert(taskId, 'Forge ' + ver, '', dir, 1, 1, TASK_DONE, '完成（旧版安装方式）');
        const r: ForgeInstallResult = {
          ok: true,
          versionId: id,
          status: 'complete',
          message: '已安装 ' + id + '（旧版 Forge，无需运行安装器）'
        };
        return r;
      }

      // ---- 路线 B：现代版（含 1.12.2 这类 spec 0 但自带 maven 的安装器）----
      const versionJsonPath: string = unpack + '/version.json';
      if (!MinecraftService.exists(versionJsonPath)) {
        Downloads.upsert(taskId, 'Forge ' + ver, '', work, 0, 0, TASK_FAILED, '安装器缺少 version.json');
        return ForgeInstaller.fail('安装器结构异常（缺少 version.json）');
      }
      const versionText: string = fs.readTextSync(versionJsonPath);
      const v2: VersionFull = VersionMeta.parse(versionText);
      const id2: string = v2.id !== undefined && v2.id.length > 0 ? v2.id
        : ('forge-' + mc + '-' + ver);
      const dir2: string = gameDir + '/versions/' + id2;
      MinecraftService.ensureDir(dir2);
      Downloads.writeText(dir2 + '/' + id2 + '.json', versionText);

      // 安装器自带的 maven/ 目录要放进 libraries：
      // Forge 主 jar 在 version.json 里 url 为空，只能从这里取
      const bundled: string = unpack + '/maven';
      if (MinecraftService.exists(bundled)) {
        Downloads.upsert(taskId, 'Forge ' + ver, '', dir2, 0, 0, TASK_RUNNING, '释放安装器内置库');
        ForgeInstaller.copyDir(bundled, gameDir + '/libraries');
      }

      Downloads.upsert(taskId, 'Forge ' + ver, '', dir2, 0, 0, TASK_RUNNING, '补齐库文件');
      await VersionInstaller.fillLibraries(id2, gameDir);

      // processors 为空说明不需要跑 Java，安装到此即完整
      const procCount: number = profile.processors !== undefined && profile.processors !== null
        ? profile.processors.length : 0;
      if (procCount === 0) {
        Downloads.upsert(taskId, 'Forge ' + ver, '', dir2, 1, 1, TASK_DONE, '完成（无需运行安装器）');
        const done: ForgeInstallResult = {
          ok: true,
          versionId: id2,
          status: 'complete',
          message: '已安装 ' + id2 + '（该版本不需要运行安装器 processor）'
        };
        return done;
      }

      Downloads.upsert(taskId, 'Forge ' + ver, '', dir2, 1, 1, TASK_FAILED,
        '已写入版本与库，但 ' + procCount + ' 个 processor 需要 JVM');
      const r2: ForgeInstallResult = {
        ok: false,
        versionId: id2,
        status: 'partial',
        message: '已写入 ' + id2 + ' 的版本 JSON 与库文件。' +
          '但该版本的安装器有 ' + procCount + ' 个 processor（srg 重映射、打补丁等），它们是 Java 程序，' +
          '必须由 JVM 执行；当前没有可用的 Java 运行时，因此该版本还不能直接启动。'
      };
      return r2;
    } catch (e) {
      const err: Error = e as Error;
      hilog.error(DOMAIN, TAG, 'forge install failed: %{public}s', err.message);
      Downloads.upsert(taskId, 'Forge ' + ver, '', work, 0, 0, TASK_FAILED, err.message);
      return ForgeInstaller.fail(err.message);
    } finally {
      ForgeInstaller.removeTree(work);
    }
  }

  /** 依次尝试新版与旧版的 maven 路径 */
  private static async downloadInstaller(mc: string, ver: string, dest: string): Promise<boolean> {
    const candidates: string[] = [];
    candidates.push(MAVEN + mc + '-' + ver + '/forge-' + mc + '-' + ver + '-installer.jar');
    // 1.7.10 之类的旧版 maven 目录名会重复一次 mc 版本
    candidates.push(MAVEN + mc + '-' + ver + '-' + mc + '/forge-' + mc + '-' + ver + '-' + mc + '-installer.jar');
    for (let i = 0; i < candidates.length; i++) {
      try {
        await Downloads.downloadToFile(candidates[i], dest);
        if (MinecraftService.exists(dest)) {
          return true;
        }
      } catch (e) {
        // 试下一个
      }
    }
    return false;
  }

  private static fail(msg: string): ForgeInstallResult {
    const r: ForgeInstallResult = { ok: false, versionId: '', status: 'failed', message: msg };
    return r;
  }

  /** 递归复制目录（把安装器自带的 maven/ 放进 libraries） */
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
        ForgeInstaller.copyDir(s, d);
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
          ForgeInstaller.removeTree(full);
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
