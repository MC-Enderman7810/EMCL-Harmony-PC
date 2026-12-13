import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  Account, Settings, InstalledVersion, VersionSummary, DownloadTask, NewsItem, LogLine,
  ACC_MICROSOFT, ACC_THIRD, LAUNCH_OK
} from './Types';
import { Store } from '../service/Store';
import { K_ACCENT } from '../utils/Theme';
import { OfflineAuth, MsAuth, YggAuth, DEFAULT_MS_CLIENT_ID } from '../service/Auth';
import { MinecraftService } from '../service/MinecraftService';
import { LaunchService, RuntimeStatus, NativeJavaRuntime } from '../service/Launch';

const TAG: string = 'EMCLCore';
const DOMAIN: number = 0x0001;

/** AppStorage 键名集中管理，避免拼写漂移 */
export const K_SETTINGS: string = 'pcl_settings';
export const K_ACCOUNTS: string = 'pcl_accounts';
export const K_INSTALLED: string = 'pcl_installed';
export const K_ONLINE: string = 'pcl_online_versions';
export const K_TASKS: string = 'pcl_tasks';
export const K_NEWS: string = 'pcl_news';
export const K_LOGS: string = 'pcl_logs';
export const K_PAGE: string = 'pcl_page';
export const K_SAFE_TOP: string = 'safeTop';
export const K_SAFE_BOTTOM: string = 'safeBottom';
export const K_BUSY: string = 'pcl_busy';
export const K_RUNTIME: string = 'pcl_runtime_ready';
export const K_RUNTIME_NOTE: string = 'pcl_runtime_note';

/**
 * 应用核心：负责初始化、状态写入 AppStorage、以及所有业务动作。
 * 界面层只读 AppStorage，写操作一律通过这里，保证单一数据流向。
 */
export class Core {
  private static context: common.UIAbilityContext | undefined = undefined;
  private static booted: boolean = false;

  static async init(context: common.UIAbilityContext): Promise<void> {
    if (Core.booted) {
      return;
    }
    Core.context = context;
    await Store.init(context);

    const settings: Settings = await Store.loadSettings();
    const accounts: Account[] = await Store.loadAccounts();
    const installed: InstalledVersion[] = await Store.loadInstalled();

    Core.put(K_SETTINGS, settings);
    // 强调色单独放一个键，Theme 直接读它，改色后所有界面立即刷新
    Core.put(K_ACCENT, settings.accent);
    // 主题模式交回系统，资源色随之切换
    Core.applyColorMode(context, settings.colorMode);
    Core.put(K_ACCOUNTS, accounts);
    Core.put(K_INSTALLED, installed);
    Core.put(K_TASKS, [] as DownloadTask[]);
    Core.put(K_ONLINE, [] as VersionSummary[]);
    Core.put(K_LOGS, [] as LogLine[]);
    Core.put(K_PAGE, 0);
    Core.put(K_BUSY, '');
    Core.put(K_NEWS, Core.buildNews());

    Core.log('info', '启动器已就绪，配置文件加载完成');

    // 首次启动准备目录结构
    const ready: boolean = await LaunchService.prepareGameDir(settings);
    if (ready) {
      Core.log('info', '游戏目录就绪：' + settings.gameDir);
    } else {
      Core.log('warn', '游戏目录不可写，请在设置中更换目录');
    }

    // 接入原生 Java 运行时宿主（libjvruntime.so）
    LaunchService.setRuntime(new NativeJavaRuntime());

    const runtime: RuntimeStatus = await LaunchService.probe(settings);
    Core.put(K_RUNTIME, runtime.available);
    Core.put(K_RUNTIME_NOTE, runtime.note);
    Core.log('warn', '运行时探测：' + runtime.name + ' — ' + runtime.note);

    Core.booted = true;
  }

  /* ---------------- 基础读写 ---------------- */

  /**
   * 应用深浅色模式：follow / light / dark。
   * 交回系统管理，页面里的资源色会自动切换，不需要逐个判断。
   */
  static applyColorMode(context: common.UIAbilityContext, mode: string): void {
    let target: ConfigurationConstant.ColorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    if (mode === 'dark') {
      target = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    } else if (mode === 'light') {
      target = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    }
    try {
      context.getApplicationContext().setColorMode(target);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'setColorMode failed');
    }
  }

  static put<T>(key: string, value: T): void {
    AppStorage.setOrCreate<T>(key, value);
  }

  static settings(): Settings {
    const s: Settings | undefined = AppStorage.get<Settings>(K_SETTINGS);
    return s !== undefined ? s : Store.defaultSettings();
  }

  static accounts(): Account[] {
    const a: Account[] | undefined = AppStorage.get<Account[]>(K_ACCOUNTS);
    return a !== undefined ? a : [];
  }

  static installed(): InstalledVersion[] {
    const v: InstalledVersion[] | undefined = AppStorage.get<InstalledVersion[]>(K_INSTALLED);
    return v !== undefined ? v : [];
  }

  /** 当前选中账户 */
  static activeAccount(): Account | undefined {
    const s: Settings = Core.settings();
    const list: Account[] = Core.accounts();
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === s.activeAccountId) {
        return list[i];
      }
    }
    return list.length > 0 ? list[0] : undefined;
  }

  /** 当前选中版本 */
  static activeVersion(): InstalledVersion | undefined {
    const s: Settings = Core.settings();
    const list: InstalledVersion[] = Core.installed();
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === s.activeVersionId) {
        return list[i];
      }
    }
    return list.length > 0 ? list[0] : undefined;
  }

  /* ---------------- 设置 ---------------- */

  /**
   * 以「克隆 + 覆盖 + 整体替换」的方式更新设置。
   * 必须换新对象，否则 AppStorage 不会通知订阅方刷新。
   */
  static async patchSettings(mutate: (s: Settings) => void): Promise<void> {
    const old: Settings = Core.settings();
    const next: Settings = {
      gameDir: old.gameDir,
      javaPath: old.javaPath,
      maxMemoryMb: old.maxMemoryMb,
      minMemoryMb: old.minMemoryMb,
      jvmArgs: old.jvmArgs,
      jvmGc: old.jvmGc,
      downloadSource: old.downloadSource,
      activeAccountId: old.activeAccountId,
      activeVersionId: old.activeVersionId,
      hideAfterLaunch: old.hideAfterLaunch,
      msClientId: old.msClientId,
      accent: old.accent,
      colorMode: old.colorMode,
      isolationMode: old.isolationMode,
      holidayPreset: old.holidayPreset,
      customBackground: old.customBackground
    };
    mutate(next);
    Core.put(K_SETTINGS, next);
    await Store.saveSettings(next);
  }

  /* ---------------- 账户 ---------------- */

  static async addAccount(acc: Account): Promise<void> {
    const list: Account[] = Core.accounts().slice();
    list.push(acc);
    Core.put(K_ACCOUNTS, list);
    await Store.saveAccounts(list);
    await Core.patchSettings((s: Settings) => {
      s.activeAccountId = acc.id;
    });
    Core.log('info', '已添加账户：' + acc.name);
  }

  static async selectAccount(id: string): Promise<void> {
    await Core.patchSettings((s: Settings) => {
      s.activeAccountId = id;
    });
  }

  static async removeAccount(id: string): Promise<void> {
    const list: Account[] = Core.accounts().filter((a: Account) => a.id !== id);
    Core.put(K_ACCOUNTS, list);
    await Store.saveAccounts(list);
    const s: Settings = Core.settings();
    if (s.activeAccountId === id) {
      await Core.patchSettings((cfg: Settings) => {
        cfg.activeAccountId = list.length > 0 ? list[0].id : '';
      });
    }
    Core.log('info', '已移除账户，剩余 ' + list.length + ' 个');
  }

  /** 离线登录 */
  static async loginOffline(name: string): Promise<Account> {
    const acc: Account = await OfflineAuth.create(name);
    await Core.addAccount(acc);
    return acc;
  }

  /** 微软登录（传入网页授权拿到的 code） */
  static async loginMicrosoft(code: string): Promise<Account> {
    const clientId: string = Core.settings().msClientId.length > 0
      ? Core.settings().msClientId : DEFAULT_MS_CLIENT_ID;
    Core.log('info', '开始微软认证链…');
    const acc: Account = await MsAuth.loginWithCode(code, clientId);
    await Core.addAccount(acc);
    Core.log('info', '微软账户登录成功：' + acc.name);
    return acc;
  }

  /** 第三方（authlib-injector）登录 */
  static async loginThirdParty(server: string, user: string, pass: string): Promise<Account> {
    Core.log('info', '正在连接验证服务器…');
    const acc: Account = await YggAuth.authenticate(server, user, pass);
    await Core.addAccount(acc);
    Core.log('info', '第三方登录成功：' + acc.name + ' @ ' + acc.server);
    return acc;
  }

  /** 刷新令牌：微软与第三方分开处理 */
  static async refreshAccount(acc: Account): Promise<Account> {
    if (acc.kind === ACC_MICROSOFT) {
      const clientId: string = Core.settings().msClientId;
      const fresh: Account = await MsAuth.refresh(acc, clientId);
      await Core.replaceAccount(fresh);
      return fresh;
    }
    if (acc.kind === ACC_THIRD) {
      const fresh: Account = await YggAuth.refresh(acc);
      await Core.replaceAccount(fresh);
      return fresh;
    }
    throw new Error('离线账户无需刷新凭据');
  }

  /** 把刷新/重新登录后的账户写回列表，保持原 id 与位置 */
  static async replaceAccount(acc: Account): Promise<void> {
    const list: Account[] = Core.accounts().slice();
    let replaced: boolean = false;
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === acc.id) {
        list[i] = acc;
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      list.push(acc);
    }
    Core.put(K_ACCOUNTS, list);
    await Store.saveAccounts(list);
  }

  /* ---------------- 版本 ---------------- */

  static async fetchOnlineVersions(): Promise<VersionSummary[]> {
    const source: string = Core.settings().downloadSource;
    Core.log('info', '拉取版本清单，下载源：' + source);
    const list: VersionSummary[] = await MinecraftService.fetchVersions(source);
    Core.put(K_ONLINE, list);
    Core.log('info', '共获取 ' + list.length + ' 个版本');
    return list;
  }

  static async scanInstalled(): Promise<InstalledVersion[]> {
    const list: InstalledVersion[] = MinecraftService.scanInstalled(Core.settings().gameDir);
    Core.put(K_INSTALLED, list);
    await Store.saveInstalled(list);
    Core.log('info', '扫描到 ' + list.length + ' 个已安装版本');
    return list;
  }

  static async selectVersion(id: string): Promise<void> {
    await Core.patchSettings((s: Settings) => {
      s.activeVersionId = id;
    });
  }

  /** 仅从启动器列表移除记录，不删除磁盘文件 */
  static async removeInstalled(id: string): Promise<void> {
    const list: InstalledVersion[] = Core.installed().filter((v: InstalledVersion) => v.id !== id);
    Core.put(K_INSTALLED, list);
    await Store.saveInstalled(list);
    const s: Settings = Core.settings();
    if (s.activeVersionId === id) {
      await Core.patchSettings((cfg: Settings) => {
        cfg.activeVersionId = list.length > 0 ? list[0].id : '';
      });
    }
    Core.log('info', '已从列表移除版本：' + id);
  }

  /* ---------------- 启动 ---------------- */

  static async launch(): Promise<string> {
    const acc: Account | undefined = Core.activeAccount();
    const ver: InstalledVersion | undefined = Core.activeVersion();
    if (acc === undefined) {
      Core.log('warn', '启动中止：没有账户');
      return '请先添加账户';
    }
    if (ver === undefined) {
      Core.log('warn', '启动中止：没有可用版本');
      return '请先下载或扫描一个游戏版本';
    }
    Core.log('info', '准备启动 ' + ver.id + '，账户 ' + acc.name);
    const result = await LaunchService.launch(acc, ver, Core.settings());
    Core.log(result.ok ? 'info' : 'error', result.message);
    if (result.ok) {
      return '';
    }
    return result.message + '\n\n' + result.detail;
  }

  static buildLaunchCommand(): string {
    const acc: Account | undefined = Core.activeAccount();
    const ver: InstalledVersion | undefined = Core.activeVersion();
    if (acc === undefined || ver === undefined) {
      return '';
    }
    return LaunchService.buildCommand(acc, ver, Core.settings());
  }

  /* ---------------- 日志 ---------------- */

  static log(level: string, text: string): void {
    const old: LogLine[] | undefined = AppStorage.get<LogLine[]>(K_LOGS);
    const list: LogLine[] = old !== undefined ? old.slice() : [];
    const now: Date = new Date();
    const t: string = Core.pad(now.getHours()) + ':' + Core.pad(now.getMinutes()) + ':' + Core.pad(now.getSeconds());
    const line: LogLine = { time: t, level: level, text: text };
    list.push(line);
    while (list.length > 300) {
      list.shift();
    }
    Core.put(K_LOGS, list);
    if (level === 'error') {
      hilog.error(DOMAIN, TAG, '%{public}s', text);
    } else {
      hilog.info(DOMAIN, TAG, '%{public}s', text);
    }
  }

  private static pad(n: number): string {
    return n < 10 ? '0' + n : '' + n;
  }

  /* ---------------- 公告 ---------------- */

  /** 首屏公告：既是引导，也是如实说明能力边界的地方 */
  private static buildNews(): NewsItem[] {
    const list: NewsItem[] = [
      {
        title: '欢迎使用 EMCL',
        body: '这是为 HarmonyOS 原生开发的 Minecraft Java 版启动器。界面参照 PCL2 的信息密度与操作路径重做，' +
          '手机保持窄栏，平板和鸿蒙电脑自动切换宽栏与双列布局。',
        time: '置顶',
        tag: '公告'
      },
      {
        title: '账户系统：三种登录方式已可用',
        body: '微软账户走完整 OAuth2 + Xbox Live + XSTS + Minecraft Services 认证链；' +
          '第三方账户支持 authlib-injector（LittleSkin 等皮肤站）；离线账户使用标准 nameUUIDFromBytes 算法生成 UUID。',
        time: '说明',
        tag: '功能'
      },
      {
        title: '新增：模组、光影、服务器与日志',
        body: '「资源」页可按当前版本与加载器从 Modrinth 检索模组与光影，一键装入 mods / shaderpacks 并支持启停；' +
          '「服务器」页内置推荐列表，人数与版本实时查询，也可添加自己的服务器；' +
          '「日志」页可一键复制错误信息（含版本、账户与最近日志），方便反馈问题。',
        time: '新功能',
        tag: '功能'
      },
      {
        title: '关于游戏运行：请先看这里',
        body: '鸿蒙原生应用没有 JVM，本机无法直接加载 Java 字节码运行 Minecraft。' +
          '本启动器的账户、版本清单、下载、配置、启动参数装配均真实可用，' +
          '「启动」会如实提示缺少运行时，并给出可直接复制到电脑执行的完整启动命令。',
        time: '重要',
        tag: '限制'
      }
    ];
    return list;
  }
}
