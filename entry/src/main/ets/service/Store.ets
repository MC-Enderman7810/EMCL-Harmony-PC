import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Account, Settings, InstalledVersion } from '../model/Types';
import { ServerEntry } from '../model/ContentTypes';

const TAG: string = 'EMCLStore';
const DOMAIN: number = 0x0001;
const STORE_NAME: string = 'pcl_harmony_store';

const KEY_ACCOUNTS: string = 'accounts';
const KEY_SETTINGS: string = 'settings';
const KEY_INSTALLED: string = 'installed';
const KEY_SERVERS: string = 'servers';

/**
 * 本地持久化。所有值以 JSON 字符串写入 Preferences，
 * 读取失败一律回退到默认值，保证启动器永远能起来。
 */
export class Store {
  private static store: preferences.Preferences | undefined = undefined;
  private static filesDir: string = '';

  static async init(context: common.UIAbilityContext): Promise<void> {
    Store.filesDir = context.filesDir;
    Store.store = await preferences.getPreferences(context, STORE_NAME);
  }

  static getFilesDir(): string {
    return Store.filesDir;
  }

  /** 默认设置：游戏目录放在应用沙箱内，避免首次启动因权限问题失败 */
  static defaultSettings(): Settings {
    const dir: string = Store.filesDir.length > 0 ? Store.filesDir : '/data/storage/el2/base/files';
    const s: Settings = {
      gameDir: dir + '/.minecraft',
      javaPath: '',
      maxMemoryMb: 2048,
      minMemoryMb: 512,
      jvmArgs: '',
      jvmGc: 'g1',
      downloadSource: 'bmclapi',
      activeAccountId: '',
      activeVersionId: '',
      hideAfterLaunch: false,
      msClientId: '00000000402b5328',
      accent: '#2F7FD1',
      colorMode: 'follow',
      isolationMode: false,
      holidayPreset: 'auto',
      customBackground: ''
    };
    return s;
  }

  static async loadSettings(): Promise<Settings> {
    const fallback: Settings = Store.defaultSettings();
    const raw: string = await Store.readString(KEY_SETTINGS);
    if (raw.length === 0) {
      return fallback;
    }
    try {
      const parsed: Settings = JSON.parse(raw) as Settings;
      // 逐字段兜底，避免旧版本数据缺字段导致 undefined
      return {
        gameDir: parsed.gameDir !== undefined ? parsed.gameDir : fallback.gameDir,
        javaPath: parsed.javaPath !== undefined ? parsed.javaPath : fallback.javaPath,
        maxMemoryMb: parsed.maxMemoryMb !== undefined ? parsed.maxMemoryMb : fallback.maxMemoryMb,
        minMemoryMb: parsed.minMemoryMb !== undefined ? parsed.minMemoryMb : fallback.minMemoryMb,
        jvmArgs: parsed.jvmArgs !== undefined ? parsed.jvmArgs : fallback.jvmArgs,
        jvmGc: parsed.jvmGc !== undefined ? parsed.jvmGc : fallback.jvmGc,
        downloadSource: parsed.downloadSource !== undefined ? parsed.downloadSource : fallback.downloadSource,
        activeAccountId: parsed.activeAccountId !== undefined ? parsed.activeAccountId : '',
        activeVersionId: parsed.activeVersionId !== undefined ? parsed.activeVersionId : '',
        hideAfterLaunch: parsed.hideAfterLaunch !== undefined ? parsed.hideAfterLaunch : false,
        msClientId: parsed.msClientId !== undefined && parsed.msClientId.length > 0
          ? parsed.msClientId : fallback.msClientId,
        accent: parsed.accent !== undefined && parsed.accent.length === 7
          ? (parsed.accent.toLowerCase() === '#8a5cd1' ? fallback.accent : parsed.accent)
          : fallback.accent,
        colorMode: parsed.colorMode !== undefined ? parsed.colorMode : fallback.colorMode,
        isolationMode: parsed.isolationMode !== undefined ? parsed.isolationMode : false,
        holidayPreset: parsed.holidayPreset !== undefined ? parsed.holidayPreset : 'auto',
        customBackground: parsed.customBackground !== undefined ? parsed.customBackground : ''
      };
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'loadSettings parse failed');
      return fallback;
    }
  }

  static async saveSettings(s: Settings): Promise<void> {
    await Store.writeString(KEY_SETTINGS, JSON.stringify(s));
  }

  static async loadAccounts(): Promise<Account[]> {
    const raw: string = await Store.readString(KEY_ACCOUNTS);
    if (raw.length === 0) {
      return [];
    }
    try {
      const arr: Account[] = JSON.parse(raw) as Account[];
      return arr !== null && arr !== undefined ? arr : [];
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'loadAccounts parse failed');
      return [];
    }
  }

  static async saveAccounts(list: Account[]): Promise<void> {
    await Store.writeString(KEY_ACCOUNTS, JSON.stringify(list));
  }

  static async loadInstalled(): Promise<InstalledVersion[]> {
    const raw: string = await Store.readString(KEY_INSTALLED);
    if (raw.length === 0) {
      return [];
    }
    try {
      const arr: InstalledVersion[] = JSON.parse(raw) as InstalledVersion[];
      return arr !== null && arr !== undefined ? arr : [];
    } catch (e) {
      return [];
    }
  }

  static async saveInstalled(list: InstalledVersion[]): Promise<void> {
    await Store.writeString(KEY_INSTALLED, JSON.stringify(list));
  }

  /** 自定义服务器列表（内置推荐不落盘） */
  static async loadServers(): Promise<ServerEntry[]> {
    const raw: string = await Store.readString(KEY_SERVERS);
    if (raw.length === 0) {
      return [];
    }
    try {
      const arr: ServerEntry[] = JSON.parse(raw) as ServerEntry[];
      return arr !== null && arr !== undefined ? arr : [];
    } catch (e) {
      return [];
    }
  }

  static async saveServers(list: ServerEntry[]): Promise<void> {
    await Store.writeString(KEY_SERVERS, JSON.stringify(list));
  }

  private static async readString(key: string): Promise<string> {
    if (Store.store === undefined) {
      return '';
    }
    try {
      const v: preferences.ValueType = await Store.store.get(key, '');
      return typeof v === 'string' ? v : '';
    } catch (e) {
      return '';
    }
  }

  private static async writeString(key: string, value: string): Promise<void> {
    if (Store.store === undefined) {
      return;
    }
    try {
      await Store.store.put(key, value);
      await Store.store.flush();
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'write %{public}s failed', key);
    }
  }
}
