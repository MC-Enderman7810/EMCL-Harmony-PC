import jvruntime from 'libjvruntime.so';
import { fileIo as fs } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Store } from './Store';

const TAG: string = 'EMCLNativeJre';
const DOMAIN: number = 0x0001;

/** 原生 probe 返回结构 */
export interface JreProbeResult {
  found: boolean;
  javaBin: string;
  jvmLib: string;
  version: string;
  arch: string;
  launcherArch: string;
  error: string;
}

/** 原生 dlopenJvm 返回结构 */
export interface JvmLoadResult {
  ok: boolean;
  libjvm: string;
  symbol: string;
  error: string;
}

/** 原生 sysInfo 返回结构 */
export interface DeviceInfoResult {
  ok: boolean;
  arch: string;
  kernel: string;
  totalMemMb: number;
  pageSize: number;
  cores: number;
}

/** 原生 startVm 返回结构 */
export interface JvmStartResult {
  ok: boolean;
  message: string;
}

/** 原生 pollVm 返回结构（state: idle/creating/running/done/failed） */
export interface JvmStatus {
  state: string;
  error: string;
  version: string;
  vmName: string;
  vmVersion: string;
  osArch: string;
  mainRan: boolean;
  mainClass: string;
  mainError: string;
  output: string;
  costMs: number;
}

/**
 * 原生 Java 运行时宿主（libjvruntime.so）的 ArkTS 门面。
 *
 * 它本身不携带 JRE——这是有意的。鸿蒙原生进程里没有 JVM，
 * 必须先放入一份「为 HarmonyOS 编译」的 JRE，这里负责：
 * 结构探测、架构校验、进程内加载测试、拉起 java 进程、装 JRE 包。
 */
export class NativeJre {
  /** JRE 安装目录（应用沙箱内） */
  static dir(): string {
    return Store.getFilesDir() + '/jre';
  }

  static logPath(): string {
    const dir: string = Store.getFilesDir() + '/logs';
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
    } catch (e) {
      // 已存在
    }
    return dir + '/java.log';
  }

  /**
   * 探测。JRE 压缩包解压后常常多一层目录（如 jdk-17.0.2/bin），
   * 所以先在根目录找 bin/java，找不到再看唯一子目录。
   */
  static probe(): JreProbeResult {
    return NativeJre.probeAt(NativeJre.dir());
  }

  /** 探测任意目录（同样会向下找一层嵌套） */
  static probeAt(dir: string): JreProbeResult {
    if (dir === undefined || dir === null || dir.length === 0) {
      return NativeJre.probeDir('');
    }
    return NativeJre.probeDir(NativeJre.resolveNested(dir));
  }

  /** 在指定目录拉起 java 进程 */
  static spawnAt(dir: string, args: string[]): number {
    const p: JreProbeResult = NativeJre.probeAt(dir);
    if (!p.found) {
      return -2;
    }
    return jvruntime.spawnJava(p.javaBin, JSON.stringify(args), Store.getFilesDir(), NativeJre.logPath());
  }

  static probeDir(dir: string): JreProbeResult {
    const raw: string = jvruntime.probe(dir);
    try {
      return JSON.parse(raw) as JreProbeResult;
    } catch (e) {
      const fallback: JreProbeResult = {
        found: false, javaBin: '', jvmLib: '', version: '',
        arch: '', launcherArch: '', error: '原生探测返回无法解析：' + raw
      };
      return fallback;
    }
  }

  /** 找到真正含 bin/java 的那一层 */
  static resolveRoot(): string {
    return NativeJre.resolveNested(NativeJre.dir());
  }

  /** 在给定根目录下定位真正含 bin/java 的那一层 */
  static resolveNested(base: string): string {
    if (!NativeJre.exists(base)) {
      return base;
    }
    if (NativeJre.exists(base + '/bin/java')) {
      return base;
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(base);
    } catch (e) {
      return base;
    }
    let candidate: string = '';
    let count: number = 0;
    for (let i = 0; i < names.length; i++) {
      const full: string = base + '/' + names[i];
      if (!NativeJre.isDir(full)) {
        continue;
      }
      count++;
      candidate = full;
      if (NativeJre.exists(full + '/bin/java')) {
        return full;
      }
    }
    // 只有唯一子目录时，即使没有 bin/java 也交给它，便于报出更准确的错误
    return count === 1 ? candidate : base;
  }

  /** 进程内加载 libjvm.so 并解析 JNI_CreateJavaVM（不创建 VM）；不传目录则用旧布局 */
  static tryLoadJvm(dir: string): JvmLoadResult {
    const root: string = dir !== undefined && dir !== null && dir.length > 0
      ? NativeJre.resolveNested(dir) : NativeJre.resolveRoot();
    const raw: string = jvruntime.dlopenJvm(root);
    try {
      return JSON.parse(raw) as JvmLoadResult;
    } catch (e) {
      const fallback: JvmLoadResult = { ok: false, libjvm: '', symbol: '', error: raw };
      return fallback;
    }
  }

  /** 设备物理内存 / 架构 / 核数，用于内存默认值与告警 */
  static sysInfo(): DeviceInfoResult {
    const fallback: DeviceInfoResult = {
      ok: false, arch: '', kernel: '', totalMemMb: 0, pageSize: 0, cores: 0
    };
    try {
      const raw: string = jvruntime.sysInfo();
      return JSON.parse(raw) as DeviceInfoResult;
    } catch (e) {
      return fallback;
    }
  }

  /**
   * 把自检类写到沙箱里，返回类目录（给 -Djava.class.path 用）。
   * 类文件来自 rawfile/probe/mjhl-probe.bin（.class 后缀会被资源打包器跳过，
   * 所以落盘时再改回 .class），随包分发，不需要联网。
   */
  static probeClassDir(context: common.UIAbilityContext): string {
    const dir: string = Store.getFilesDir() + '/probe/classes';
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'mkdir probe dir failed');
    }
    const target: string = dir + '/MjhlProbe.class';
    try {
      const bytes: Uint8Array = context.resourceManager.getRawFileContentSync('probe/mjhl-probe.bin');
      const buf: ArrayBuffer = bytes.buffer as ArrayBuffer;
      const file = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, buf);
      fs.closeSync(file);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'write probe class failed');
    }
    return dir;
  }

  /** 真正创建 JVM（立即返回，结果用 pollVm 取） */
  static startVm(dir: string, vmArgs: string[], mainClass: string,
                 mainArgs: string[], logPath: string): JvmStartResult {
    const fallback: JvmStartResult = { ok: false, message: '原生调用失败' };
    if (dir === undefined || dir === null || dir.length === 0) {
      const none: JvmStartResult = { ok: false, message: '没有指定 JRE 目录' };
      return none;
    }
    try {
      const raw: string = jvruntime.startVm(dir, JSON.stringify(vmArgs), mainClass,
        JSON.stringify(mainArgs), logPath);
      return JSON.parse(raw) as JvmStartResult;
    } catch (e) {
      const err: Error = e as Error;
      hilog.error(DOMAIN, TAG, 'startVm failed: %{public}s', err.message);
      return fallback;
    }
  }

  /** 查 JVM 状态 */
  static pollVm(): JvmStatus {
    const fallback: JvmStatus = {
      state: 'idle', error: '', version: '', vmName: '', vmVersion: '', osArch: '',
      mainRan: false, mainClass: '', mainError: '', output: '', costMs: 0
    };
    try {
      const raw: string = jvruntime.pollVm();
      return JSON.parse(raw) as JvmStatus;
    } catch (e) {
      return fallback;
    }
  }

  /** 尽最大努力停止 JVM */
  static stopVm(): boolean {
    try {
      return jvruntime.stopVm();
    } catch (e) {
      return false;
    }
  }

  /**
   * 自检：用给定 JRE 创建一个真 JVM，跑 rawfile 里的 MjhlProbe.main()。
   * vmArgs 由调用方给（通常是 JvmOptions.build(settings)），
   * 这样界面上的参数就是实际传给虚拟机的参数。
   */
  static selfTest(context: common.UIAbilityContext, dir: string, vmArgs: string[]): JvmStartResult {
    const classDir: string = NativeJre.probeClassDir(context);
    const args: string[] = [];
    for (let i = 0; i < vmArgs.length; i++) {
      args.push(vmArgs[i]);
    }
    args.push('-Djava.class.path=' + classDir);
    args.push('-Dfile.encoding=UTF-8');
    NativeJre.logPath();
    const log: string = Store.getFilesDir() + '/logs/probe.out';
    return NativeJre.startVm(dir, args, 'MjhlProbe', [], log);
  }

  /**
   * 拉起 java 进程。
   * args 为不含 java 可执行文件本身的参数表。
   * 返回 pid；负值代表失败（-errno）。
   */
  static spawn(args: string[]): number {    const p: JreProbeResult = NativeJre.probe();
    if (!p.found) {
      return -2;
    }
    return jvruntime.spawnJava(p.javaBin, JSON.stringify(args), Store.getFilesDir(), NativeJre.logPath());
  }

  static isAlive(pid: number): boolean {
    return jvruntime.isAlive(pid);
  }

  static kill(pid: number): boolean {
    return jvruntime.killProcess(pid);
  }

  static readLog(maxBytes: number): string {
    let text: string = '';
    try {
      text = jvruntime.readTail(NativeJre.logPath(), maxBytes);
    } catch (e) {
      text = '';
    }
    return text;
  }

  /**
   * 从 zip 安装 JRE：选包 → 复制进沙箱 → 解压到指定目录。
   * 解压前会清理旧目录，避免新旧文件混在一起导致版本错乱。
   */
  static async installFromZip(context: common.UIAbilityContext, targetDir: string): Promise<string> {
    const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.zip'];
    const uris: string[] = await docPicker.select(options);
    if (uris === undefined || uris === null || uris.length === 0) {
      return '';
    }
    const uri: string = uris[0];

    const target: string = targetDir;
    NativeJre.removeTree(target);
    try {
      fs.mkdirSync(target, true);
    } catch (e) {
      throw new Error('无法创建 JRE 目录');
    }

    const tmpZip: string = Store.getFilesDir() + '/jre_install.zip';
    try {
      fs.copyFileSync(uri, tmpZip);
    } catch (e) {
      const err: Error = e as Error;
      throw new Error('读取所选文件失败：' + err.message);
    }

    try {
      await zlib.decompressFile(tmpZip, target);
    } catch (e) {
      const err: Error = e as Error;
      hilog.error(DOMAIN, TAG, 'decompress failed');
      throw new Error('解压失败，请确认是标准 zip 包：' + err.message);
    } finally {
      try {
        fs.unlinkSync(tmpZip);
      } catch (e) {
        // 忽略
      }
    }
    return NativeJre.resolveNested(target);
  }

  /** 递归删除目录 */
  static removeTree(path: string): void {
    if (!NativeJre.exists(path)) {
      return;
    }
    try {
      fs.rmdirSync(path);
    } catch (e) {
      // 非空或失败，忽略
    }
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
