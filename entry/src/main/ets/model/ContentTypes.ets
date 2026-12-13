/**
 * 内容管理（模组 / 光影）与服务器相关的数据类型。
 */

/** 内容类型标识 */
export const KIND_MOD: string = 'mod';
export const KIND_SHADER: string = 'shader';
export const KIND_RESOURCEPACK: string = 'resourcepack';
export const KIND_DATAPACK: string = 'datapack';
export const KIND_MODPACK: string = 'modpack';

/** 本地已安装的模组 / 光影 / 资源包文件 */
export interface ContentFile {
  /** 展示名（去掉扩展名与 .disabled） */
  name: string;
  /** 磁盘上的真实文件名 */
  filename: string;
  path: string;
  size: number;
  /** 是否启用 */
  enabled: boolean;
}

/** 某个存档下的数据包 */
export interface DataPackEntry {
  name: string;
  filename: string;
  path: string;
  size: number;
  enabled: boolean;
}

/* ---------------- Modrinth ---------------- */

export interface ModHit {
  project_id: string;
  slug: string;
  title: string;
  description: string;
  author: string;
  downloads: number;
  follows: number;
  icon_url: string;
  project_type: string;
}

export interface ModSearchJson {
  hits: ModHit[];
  total_hits: number;
  offset: number;
  limit: number;
}

export interface ModVersionFile {
  url: string;
  filename: string;
  size: number;
  primary: boolean;
}

export interface ModVersion {
  id: string;
  name: string;
  version_number: string;
  game_versions: string[];
  loaders: string[];
  files: ModVersionFile[];
  downloads: number;
  date_published: string;
}

/* ---------------- 服务器 ---------------- */

export interface ServerEntry {
  id: string;
  name: string;
  address: string;
  /** 类型说明，如「小游戏」「生存」 */
  note: string;
  builtin: boolean;
}

export interface ServerStatus {
  address: string;
  checked: boolean;
  online: boolean;
  players: number;
  maxPlayers: number;
  version: string;
  motd: string;
  error: string;
}

/** mcsrvstat.us v3 响应 */
export interface SrvMotd {
  clean: string[];
}

export interface SrvPlayers {
  online: number;
  max: number;
}

export interface SrvJson {
  online: boolean;
  players: SrvPlayers;
  version: string;
  motd: SrvMotd;
}
