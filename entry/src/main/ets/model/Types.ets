/**
 * 全局数据类型定义。
 * 说明：ArkTS 强约束下，一律使用显式 interface，不使用 any，不做对象展开。
 */

/** 账户类型 */
export const ACC_OFFLINE: number = 0;
export const ACC_MICROSOFT: number = 1;
export const ACC_THIRD: number = 2;

/** 下载任务状态 */
export const TASK_WAITING: number = 0;
export const TASK_RUNNING: number = 1;
export const TASK_DONE: number = 2;
export const TASK_FAILED: number = 3;

/** 左侧导航 */
export enum NavPage {
  HOME = 0,
  ACCOUNT = 1,
  SKIN = 2,
  SERVER = 3,
  VERSION = 4,
  RESOURCE = 5,
  DOWNLOAD = 6,
  LOG = 7,
  SETTINGS = 8,
  ABOUT = 9
}

/** 登录账户 */
export interface Account {
  /** 本地唯一 id */
  id: string;
  /** ACC_* 之一 */
  kind: number;
  /** 游戏内显示名 */
  name: string;
  /** 无横线或带横线的 uuid 由上层格式化，这里统一存带横线格式 */
  uuid: string;
  /** 微软 / 第三方 accessToken */
  accessToken: string;
  /** 微软 / 第三方 refreshToken */
  refreshToken: string;
  /** 第三方登录的 authlib-injector 服务器地址，微软/离线为空 */
  server: string;
  /** token 过期时间戳（毫秒），离线恒为 0 */
  expiresAt: number;
  /** 皮肤模型 slim / steve */
  skinModel: string;
  /** 头像取色种子 */
  avatarSeed: string;
}

/** 启动器设置 */
export interface Settings {
  /** 游戏目录（应用沙箱内绝对路径） */
  gameDir: string;
  /** 自定义 Java 路径，空表示自动探测 */
  javaPath: string;
  /** 最大内存 MB */
  maxMemoryMb: number;
  /** 最小内存 MB */
  minMemoryMb: number;
  /** 额外 JVM 参数 */
  jvmArgs: string;
  /** 垃圾回收器：g1 / serial / parallel / zgc / ''（空=跟随 JRE 默认） */
  jvmGc: string;
  /** 下载源：mojang / bmclapi */
  downloadSource: string;
  /** 当前选中的账户 id */
  activeAccountId: string;
  /** 当前选中的版本 id */
  activeVersionId: string;
  /** 启动后自动关闭启动器 */
  hideAfterLaunch: boolean;
  /** 微软登录使用的 client id */
  msClientId: string;
  /** 强调色 #RRGGBB */
  accent: string;
  /** 颜色模式：follow / light / dark */
  colorMode: string;
  /** 版本隔离：开启后每个版本的 mods / saves / resourcepacks 独立 */
  isolationMode: boolean;
  /** 节日主页图片预设：auto / default / 具体节日 id */
  holidayPreset: string;
  /** 自定义首页背景图（应用私有目录绝对路径，空表示不用） */
  customBackground: string;
}

/** 在线版本速览 */
export interface VersionSummary {
  id: string;
  type: string;
  url: string;
  releaseTime: string;
}

/** 版本 JSON 中的单个下载项 */
export interface VersionDownloadRef {
  url: string;
  size: number;
  sha1: string;
}

export interface VersionDownloads {
  client: VersionDownloadRef;
  server: VersionDownloadRef;
}

/** 版本 JSON（只取启动与下载需要的字段） */
export interface VersionMetaJson {
  id: string;
  type: string;
  mainClass: string;
  downloads: VersionDownloads;
  assetIndex: AssetIndexRef;
}

export interface AssetIndexRef {
  id: string;
  url: string;
}

/** 版本清单 JSON */
export interface ManifestLatest {
  release: string;
  snapshot: string;
}

export interface ManifestJson {
  latest: ManifestLatest;
  versions: VersionSummary[];
}

/** 已安装版本 */
export interface InstalledVersion {
  id: string;
  dir: string;
  /** 原版 / Forge / Fabric / NeoForge */
  loader: string;
  lastPlayed: number;
}

/** 下载任务 */
export interface DownloadTask {
  id: string;
  title: string;
  url: string;
  target: string;
  total: number;
  received: number;
  state: number;
  message: string;
}

/** 公告条目 */
export interface NewsItem {
  title: string;
  body: string;
  time: string;
  tag: string;
}

/** 日志行 */
export interface LogLine {
  time: string;
  level: string;
  text: string;
}

/* ---------------- 微软认证链路 ---------------- */

export interface MsTokenJson {
  token_type: string;
  expires_in: number;
  access_token: string;
  refresh_token: string;
}

export interface XuiClaim {
  uhs: string;
}

export interface XblClaims {
  xui: XuiClaim[];
}

export interface XblJson {
  Token: string;
  DisplayClaims: XblClaims;
}

export interface McLoginJson {
  username: string;
  access_token: string;
  expires_in: number;
}

export interface McProfileJson {
  id: string;
  name: string;
  skins: McSkin[];
}

export interface McSkin {
  id: string;
  state: string;
  url: string;
  variant: string;
}

/* ---------------- 第三方（authlib-injector） ---------------- */

export interface YggProfile {
  id: string;
  name: string;
}

export interface YggAgent {
  name: string;
  version: number;
}

export interface YggAuthenticateJson {
  accessToken: string;
  clientToken: string;
  selectedProfile: YggProfile;
  availableProfiles: YggProfile[];
}

export interface YggMetaJson {
  serverName: string;
  implementationName: string;
  implementationVersion: string;
}

/* ---------------- 启动 ---------------- */

export const LAUNCH_OK: number = 0;
export const LAUNCH_NO_ACCOUNT: number = 1;
export const LAUNCH_NO_VERSION: number = 2;
export const LAUNCH_NO_RUNTIME: number = 3;
export const LAUNCH_FAILED: number = 4;

export interface LaunchResult {
  ok: boolean;
  /** LAUNCH_* 之一 */
  status: number;
  /** 面向用户的结论 */
  message: string;
  /** 详细原因（可展开查看） */
  detail: string;
  /** 装配出的启动命令行，便于用户复制到 PC 端使用 */
  command: string;
}

/**
 * 给 @StorageLink 用的占位默认值。
 * 真实数据由 Core.init 从 Preferences 载入后覆盖。
 */
export function emptySettings(): Settings {
  const s: Settings = {
    gameDir: '',
    javaPath: '',
    maxMemoryMb: 2048,
    minMemoryMb: 512,
    jvmArgs: '',
    jvmGc: 'g1',
    downloadSource: 'bmclapi',
    activeAccountId: '',
    activeVersionId: '',
    hideAfterLaunch: false,
    msClientId: '',
    accent: '#2F7FD1',
    colorMode: 'follow',
    isolationMode: false,
    holidayPreset: 'auto',
    customBackground: ''
  };
  return s;
}
