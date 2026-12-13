import { Settings } from './Types';

/**
 * 目录解析：区分「共享」与「按版本隔离」。
 *
 * 这是版本隔离的核心约定，主流启动器（Prism / MultiMC / HMCL）都这么做：
 *
 *   共享（所有版本复用，体积大，没必要复制）
 *     {root}/libraries     库
 *     {root}/assets        资源
 *     {root}/versions      版本定义与 jar
 *
 *   隔离（每个版本独立，存放会被模组/存档污染的东西）
 *     {instance}/mods
 *     {instance}/saves
 *     {instance}/resourcepacks
 *     {instance}/config
 *
 * 未开启隔离时 instance 就等于 root，行为与之前完全一致。
 */
export class GameDirs {
  /** 全局根目录 */
  static root(s: Settings): string {
    return s.gameDir;
  }

  /** 共享库目录（与隔离无关） */
  static libraries(s: Settings): string {
    return s.gameDir + '/libraries';
  }

  /** 共享资源目录（与隔离无关） */
  static assets(s: Settings): string {
    return s.gameDir + '/assets';
  }

  /** 版本定义目录（与隔离无关） */
  static versions(s: Settings): string {
    return s.gameDir + '/versions';
  }

  /** 该版本实际使用的游戏目录：开启隔离时落在 versions/{id} 下 */
  static instance(s: Settings, versionId: string): string {
    if (s.isolationMode !== true) {
      return s.gameDir;
    }
    if (versionId === undefined || versionId === null || versionId.length === 0) {
      return s.gameDir;
    }
    return s.gameDir + '/versions/' + versionId;
  }

  /** 某个版本的 mods 目录 */
  static mods(s: Settings, versionId: string): string {
    return GameDirs.instance(s, versionId) + '/mods';
  }

  /** 某个版本的存档目录 */
  static saves(s: Settings, versionId: string): string {
    return GameDirs.instance(s, versionId) + '/saves';
  }
}
