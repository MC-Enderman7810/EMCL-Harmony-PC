import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  Account, Settings, InstalledVersion, LaunchResult,
  LAUNCH_OK, LAUNCH_NO_ACCOUNT, LAUNCH_NO_VERSION, LAUNCH_NO_RUNTIME, LAUNCH_FAILED,
  ACC_MICROSOFT, ACC_THIRD
} from '../model/Types';
import { MinecraftService } from './MinecraftService';
import { GameDirs } from '../model/GameDirs';
import { NativeJre, JreProbeResult, JvmLoadResult } from './NativeJre';
import { JreRegistry, JavaRuntimeEntry } from './JreRegistry';
import { JvmOptions } from './JvmOptions';
import { VersionMeta, ResolvedVersion } from './VersionMeta';
import { VersionLoader } from './VersionLoader';

const TAG: string = 'EMCLLaunch';
const DOMAIN: number = 0x0001;

/** 运行时探测结果，用于在界面上如实展示「能不能玩」 */
export interface RuntimeStatus {
  /** 是否找到可用的 JVM */
  available: boolean;
  /** 运行时名称，如 "未安装" */
  name: string;
  /** 一句话说明 */
  note: string;
  /** 候选路径 */
  candidates: string[];
}

/**
 * Java 运行时抽象层。
 *
 * 为什么是抽象：鸿蒙原生应用运行在 ArkTS 运行时上，没有 JVM，
 * 也不能直接加载 Linux/Android 的 OpenJDK。要真正跑起 Minecraft Java 版，
 * 需要为 HarmonyOS 编译的 JDK（含 AWT/JNI/GL 绑定）以及图形桥接层。
 * 这里定义统一接口，等原生运行时接入后只需实现本接口即可，上层无需改动。
 */
export interface JavaRuntime {
  readonly id: string;

  /** 运行时是否就绪 */
  isAvailable(): Promise<boolean>;

  /** 执行 java 进程，返回进程号；未就绪时抛错 */
  exec(args: string[]): Promise<number>;
}

/** 当前环境下的真实实现：明确报告不可用，绝不伪装成功 */
export class UnavailableRuntime implements JavaRuntime {
  readonly id: string = 'harmony-arkts-no-jvm';

  async isAvailable(): Promise<boolean> {
    return false;
  }

  async exec(args: string[]): Promise<number> {
    throw new Error('当前设备没有可用的 Java 运行时，无法执行 java 进程');
  }
}

/**
 * 原生运行时实现：把启动交给 libjvruntime.so。
 *
 * 只有在沙箱里放入了「为 HarmonyOS 编译」的 JRE 才会返回可用；
 * 否则如实报告缺失，并把原生探测的具体原因透出来。
 */
export class NativeJavaRuntime implements JavaRuntime {
  readonly id: string = 'mjhl-native-jre';
  /** 当前选中的运行时根目录，由 LaunchService 依据版本所需 Java 版本选定 */
  private dir: string = '';

  setDir(dir: string): void {
    this.dir = dir;
  }

  getDir(): string {
    return this.dir;
  }

  async isAvailable(): Promise<boolean> {
    if (this.dir.length === 0) {
      return false;
    }
    const p: JreProbeResult = NativeJre.probeAt(this.dir);
    return p.found;
  }

  async exec(args: string[]): Promise<number> {
    if (this.dir.length === 0) {
      throw new Error('没有选中的 Java 运行时');
    }
    const p: JreProbeResult = NativeJre.probeAt(this.dir);
    if (!p.found) {
      throw new Error('未检测到可用的 JRE：' + p.error);
    }
    // args[0] 是 java 可执行文件本身，原生侧会自己填
    const real: string[] = args.length > 1 ? args.slice(1) : [];
    const pid: number = NativeJre.spawnAt(this.dir, real);
    if (pid <= 0) {
      throw new Error('拉起 java 进程失败（errno=' + (-pid) + '）。' +
        '若错误为 EPERM/EACCES，说明当前系统限制了应用 fork 子进程。');
    }
    return pid;
  }
}

/**
 * 启动服务：负责探测运行时 + 装配完整启动参数。
 *
 * 即使运行时不可用，也会把真实可用的启动命令行装配出来，
 * 用户可以直接复制到电脑上使用——这不是假功能，是实际可用的产物。
 */
export class LaunchService {
  private static runtime: JavaRuntime = new UnavailableRuntime();

  static setRuntime(rt: JavaRuntime): void {
    LaunchService.runtime = rt;
  }

  /** 当前版本需要的 Java 主版本；拿不到返回 0 */
  private static requiredJavaMajor(settings: Settings): number {
    const vid: string = settings.activeVersionId;
    if (vid === undefined || vid === null || vid.length === 0) {
      return 0;
    }
    const r: ResolvedVersion | undefined = VersionLoader.resolve(settings.gameDir + '/versions', vid);
    return r !== undefined ? r.javaMajor : 0;
  }

  /**
   * 探测本机 Java 运行时。
   * 多个运行时并存时，按「用户指定 → 版本所需主版本 → 任意可用」的顺序选一个。
   */
  static async probe(settings: Settings): Promise<RuntimeStatus> {
    const required: number = LaunchService.requiredJavaMajor(settings);
    const pick: JavaRuntimeEntry | undefined = JreRegistry.resolve(settings, required);
    const rt: NativeJavaRuntime = LaunchService.runtime as NativeJavaRuntime;
    rt.setDir(pick !== undefined ? pick.dir : '');

    const candidates: string[] = [];
    candidates.push('多运行时目录：' + JreRegistry.root());
    candidates.push('兼容目录：' + NativeJre.dir());
    if (required > 0) {
      candidates.push('该版本需要 Java ' + required);
    }
    const all: JavaRuntimeEntry[] = JreRegistry.scan();
    for (let i = 0; i < all.length; i++) {
      candidates.push(all[i].name + '：' + (all[i].available
        ? 'Java ' + all[i].major + '（' + all[i].arch + '）'
        : '不可用 — ' + all[i].error));
    }

    if (pick !== undefined) {
      const ok: RuntimeStatus = {
        available: true,
        name: 'Java ' + pick.major + (pick.version.length > 0 ? '（' + pick.version + '）' : ''),
        note: '已选用 ' + pick.name + '（架构 ' + (pick.arch.length > 0 ? pick.arch : '未知') + '）' +
          (required > 0 && pick.major !== required
            ? '；注意该版本建议 Java ' + required : ''),
        candidates: candidates
      };
      return ok;
    }

    let note: string = '鸿蒙原生环境缺少 JVM。原生宿主已就绪，放入一份 HarmonyOS 版 JRE 即可启用本机启动。';
    if (all.length > 0) {
      note = '检测到 ' + all.length + ' 个运行时目录，但没有一个可用：' + all[0].error;
    }
    const status: RuntimeStatus = {
      available: false,
      name: '未安装',
      note: note,
      candidates: candidates
    };
    return status;
  }

  /**
   * 装配启动参数。
   * 返回的 command 是标准 java 命令行，可直接复制到 PC 端执行。
   */
  static buildCommand(acc: Account, version: InstalledVersion, settings: Settings): string {
    // 优先按版本 JSON 装配真实类路径与官方参数模板
    const jsonPath: string = version.dir + '/' + version.id + '.json';
    if (LaunchService.pathExists(jsonPath)) {
      try {
        const resolved: ResolvedVersion | undefined =
          VersionLoader.resolve(settings.gameDir + '/versions', version.id);
        if (resolved !== undefined && resolved.libraries.length > 0) {
          return VersionMeta.buildCommand(acc, version, settings, resolved);
        }
      } catch (e) {
        // 解析失败则退回启发式装配
      }
    }
    return LaunchService.buildCommandFallback(acc, version, settings);
  }

  /** 没有版本 JSON 时的兜底：按目录约定拼一个可用命令 */
  static buildCommandFallback(acc: Account, version: InstalledVersion, settings: Settings): string {
    const root: string = settings.gameDir;
    // 游戏目录按隔离设置解析；库与资源始终在全局根下
    const gameDir: string = GameDirs.instance(settings, version.id);
    const versionDir: string = version.dir;
    const libs: string = root + '/libraries/*';
    const jar: string = versionDir + '/' + version.id + '.jar';
    const natives: string = versionDir + '/natives';
    const assets: string = root + '/assets';
    const assetIndex: string = version.id;

    const parts: string[] = [];
    parts.push('java');
    const jvmArgs: string[] = JvmOptions.build(settings);
    for (let i = 0; i < jvmArgs.length; i++) {
      parts.push(jvmArgs[i]);
    }
    parts.push('-Djava.library.path="' + natives + '"');
    parts.push('-Dminecraft.launcher.brand=EMCL');
    parts.push('-Dminecraft.launcher.version=1.0.0');

    // 第三方登录必须挂 authlib-injector，并把 API 域名指向皮肤站
    if (acc.kind === ACC_THIRD && acc.server.length > 0) {
      parts.push('-javaagent:authlib-injector.jar=' + acc.server);
      parts.push('-Dminecraft.api.auth.host=' + acc.server);
      parts.push('-Dminecraft.api.account.host=' + acc.server);
      parts.push('-Dminecraft.api.session.host=' + acc.server);
      parts.push('-Dminecraft.api.services.host=' + acc.server);
    }

    parts.push('-cp "' + libs + ';' + jar + '"');
    parts.push('net.minecraft.client.main.Main');
    parts.push('--username ' + acc.name);
    parts.push('--version ' + version.id);
    parts.push('--gameDir "' + gameDir + '"');
    parts.push('--assetsDir "' + assets + '"');
    parts.push('--assetIndex ' + assetIndex);
    parts.push('--uuid ' + acc.uuid.replace(/-/g, ''));
    parts.push('--accessToken ' + (acc.accessToken.length > 0 ? acc.accessToken : '0'));
    parts.push('--userType ' + LaunchService.userType(acc));
    parts.push('--versionType EMCL');
    return parts.join(' ');
  }

  private static userType(acc: Account): string {
    if (acc.kind === ACC_MICROSOFT) {
      return 'msa';
    }
    if (acc.kind === ACC_THIRD) {
      return 'mojang';
    }
    return 'legacy';
  }

  /**
   * 执行启动。
   * 顺序：校验账户 -> 校验版本 -> 探测运行时 -> 装配命令 -> 执行。
   * 任何一步不满足都返回结构化结果，界面据此给出准确提示。
   */
  static async launch(acc: Account, version: InstalledVersion, settings: Settings): Promise<LaunchResult> {
    if (acc === undefined || acc === null || acc.name.length === 0) {
      return LaunchService.fail(LAUNCH_NO_ACCOUNT, '还没有可用账户', '请先在「账户」页登录微软账户、第三方账户或添加离线账户。');
    }

    const versionJson: string = version.dir + '/' + version.id + '.json';
    if (!MinecraftService.exists(versionJson)) {
      return LaunchService.fail(LAUNCH_NO_VERSION, '版本文件缺失',
        '找不到 ' + versionJson + '，请重新下载该版本。');
    }

    const command: string = LaunchService.buildCommand(acc, version, settings);
    const runtimeOk: boolean = await LaunchService.runtime.isAvailable();

    if (!runtimeOk) {
      const rtDir: string = (LaunchService.runtime as NativeJavaRuntime).getDir();
      const scanDir: string = rtDir.length > 0 ? rtDir : JreRegistry.root();
      const p: JreProbeResult = NativeJre.probeAt(rtDir);
      const load: JvmLoadResult = NativeJre.tryLoadJvm(rtDir);
      const dirExists: boolean = LaunchService.pathExists(scanDir);
      const allRuntimes: JavaRuntimeEntry[] = JreRegistry.scan();

      const lines: string[] = [];
      lines.push('诊断信息：');
      lines.push('· 原生宿主 libjvruntime.so：已加载（NAPI 可用）');
      lines.push('· 多运行时目录：' + JreRegistry.root());
      lines.push('· 已扫描到运行时：' + allRuntimes.length + ' 个');
      for (let i = 0; i < allRuntimes.length && i < 5; i++) {
        lines.push('  - ' + allRuntimes[i].name + '：' +
          (allRuntimes[i].available ? 'Java ' + allRuntimes[i].major : '不可用 — ' + allRuntimes[i].error));
      }
      lines.push('· 当前选中目录：' + (rtDir.length > 0 ? rtDir : '无'));
      lines.push('· 目录状态：' + (dirExists ? '存在' : '不存在'));
      if (p.javaBin.length > 0) {
        lines.push('· java 可执行文件：' + p.javaBin);
      }
      if (p.arch.length > 0) {
        lines.push('· 架构：JRE 为 ' + p.arch +
          (p.launcherArch.length > 0 ? '，本机为 ' + p.launcherArch : ''));
      }
      lines.push('· 静态校验：' + (p.found ? '通过' : '未通过 — ' + LaunchService.orDash(p.error)));
      lines.push('· 进程内加载：' + (load.ok
        ? '成功（已解析 JNI_CreateJavaVM）'
        : '失败 — ' + LaunchService.orDash(load.error)));
      lines.push('');
      lines.push('下一步：');
      lines.push('1. 到「设置 → Java 运行时」点「安装 JRE 包」，放入一份为 HarmonyOS 编译的 JRE（zip）');
      lines.push('2. 点「测试加载」确认这份 JRE 能否被本机进程加载');
      lines.push('3. 或在下方「复制启动命令」，到电脑上执行');
      lines.push('');
      lines.push('启动参数已成功装配，命令本身是完整可用的。');

      const headline: string = !dirExists
        ? '尚未安装 Java 运行时'
        : (p.arch.length > 0 && p.launcherArch.length > 0 && p.arch !== p.launcherArch
          ? 'JRE 架构与本机不匹配'
          : 'Java 运行时不可用');

      return {
        ok: false,
        status: LAUNCH_NO_RUNTIME,
        message: headline,
        detail: lines.join('\n'),
        command: command
      };
    }

    try {
      const args: string[] = LaunchService.splitCommand(command);
      await LaunchService.runtime.exec(args);
      return {
        ok: true,
        status: LAUNCH_OK,
        message: '已发送启动指令',
        detail: '',
        command: command
      };
    } catch (e) {
      const err: Error = e as Error;
      hilog.error(DOMAIN, TAG, 'launch failed: %{public}s', err.message);
      return LaunchService.fail(LAUNCH_FAILED, '启动失败', err.message + '\n\n命令：' + command);
    }
  }

  /** 把装配好的命令拆成参数数组，供未来原生运行时使用 */
  static splitCommand(command: string): string[] {
    const out: string[] = [];
    let cur: string = '';
    let inQuote: boolean = false;
    for (let i = 0; i < command.length; i++) {
      const c: string = command.charAt(i);
      if (c === '"') {
        inQuote = !inQuote;
      } else if (c === ' ' && !inQuote) {
        if (cur.length > 0) {
          out.push(cur);
          cur = '';
        }
      } else {
        cur += c;
      }
    }
    if (cur.length > 0) {
      out.push(cur);
    }
    return out;
  }

  /** 确认游戏目录可写，首次启动自动建目录结构 */
  static async prepareGameDir(settings: Settings): Promise<boolean> {
    const dirs: string[] = [
      settings.gameDir,
      settings.gameDir + '/versions',
      settings.gameDir + '/libraries',
      settings.gameDir + '/assets',
      settings.gameDir + '/mods',
      settings.gameDir + '/saves'
    ];
    // 开启隔离时，为当前版本准备好独立的实例目录
    if (settings.isolationMode === true && settings.activeVersionId.length > 0) {
      const inst: string = GameDirs.instance(settings, settings.activeVersionId);
      dirs.push(inst);
      dirs.push(inst + '/mods');
      dirs.push(inst + '/saves');
      dirs.push(inst + '/resourcepacks');
      dirs.push(inst + '/config');
    }
    for (let i = 0; i < dirs.length; i++) {
      if (!MinecraftService.ensureDir(dirs[i])) {
        return false;
      }
    }
    try {
      const probeFile: string = settings.gameDir + '/.pcl_probe';
      const f = fs.openSync(probeFile, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
      fs.closeSync(f);
      fs.unlinkSync(probeFile);
      return true;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'game dir not writable');
      return false;
    }
  }

  /** 路径是否存在（诊断用，不抛异常） */
  static pathExists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (e) {
      return false;
    }
  }

  private static orDash(s: string): string {
    return s !== undefined && s !== null && s.length > 0 ? s : '（无）';
  }

  private static fail(status: number, message: string, detail: string): LaunchResult {
    const r: LaunchResult = {
      ok: false,
      status: status,
      message: message,
      detail: detail,
      command: ''
    };
    return r;
  }
}
