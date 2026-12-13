import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LibArtifact, ResolvedVersion, VersionFull, VersionMeta } from './VersionMeta';
import { VersionLoader } from './VersionLoader';
import { Downloads } from './Downloads';
import { Sha1 } from './Sha1';
import { MinecraftService } from './MinecraftService';
import { TASK_RUNNING, TASK_DONE, TASK_FAILED } from '../model/Types';

const TAG: string = 'EMCLInstaller';
const DOMAIN: number = 0x0001;

/**
 * 完整版本安装：版本 JSON + 客户端 jar + libraries + natives。
 *
 * 与旧实现的区别：旧版只下 JSON 与 jar，类路径用 `libraries/*` 通配符，
 * 实际启动时缺库会直接崩。这里按版本 JSON 逐个补齐依赖，并做 SHA-1 校验。
 */
export class VersionInstaller {
  /**
   * 安装一个版本。
   * 已存在且校验通过的文件会跳过，因此重复点「下载」是安全的续传行为。
   */
  static async install(versionId: string, jsonUrl: string, gameDir: string): Promise<void> {
    const taskId: string = 'install_' + versionId;
    const versionDir: string = gameDir + '/versions/' + versionId;
    if (!MinecraftService.ensureDir(versionDir)) {
      Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, versionDir, 0, 0, TASK_FAILED, '无法创建版本目录');
      return;
    }

    Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, versionDir, 0, 0, TASK_RUNNING, '获取版本 JSON');
    let v: VersionFull;
    try {
      const text: string = await Downloads.fetchText(jsonUrl);
      Downloads.writeText(versionDir + '/' + versionId + '.json', text);
      v = VersionMeta.parse(text);
    } catch (e) {
      const err: Error = e as Error;
      Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, versionDir, 0, 0, TASK_FAILED, err.message);
      return;
    }

    // 加载器版本会 inheritsFrom 原版，必须解析继承链才能拿到完整库列表
    const resolved: ResolvedVersion | undefined = VersionLoader.resolve(gameDir + '/versions', versionId);
    if (resolved === undefined) {
      Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, versionDir, 0, 0, TASK_FAILED, '版本 JSON 无法解析');
      return;
    }

    try {
      // 客户端 jar
      if (v.downloads !== undefined && v.downloads !== null &&
        v.downloads.client !== undefined && v.downloads.client !== null) {
        await VersionInstaller.ensureFile(taskId, '客户端 jar', v.downloads.client,
          versionDir, versionDir + '/' + versionId + '.jar', true);
      }

      // 类路径库
      const libs: LibArtifact[] = VersionMeta.classpathArtifacts(resolved.libraries);
      await VersionInstaller.ensureAll(taskId, '库文件', libs, gameDir + '/libraries');

      // natives
      const natives: LibArtifact[] = VersionMeta.nativesArtifacts(resolved.libraries);
      await VersionInstaller.ensureAll(taskId, '本机库', natives, gameDir + '/libraries');

      Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, versionDir, 1, 1, TASK_DONE,
        '完成：' + libs.length + ' 个库，' + natives.length + ' 个本机库');
      hilog.info(DOMAIN, TAG, 'installed %{public}s', versionId);
    } catch (e) {
      const err: Error = e as Error;
      Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, versionDir, 0, 0, TASK_FAILED, err.message);
      hilog.error(DOMAIN, TAG, 'install failed: %{public}s', err.message);
    }
  }

  /** 只补库：用于已在磁盘上的版本（例如刚装完加载器） */
  static async fillLibraries(versionId: string, gameDir: string): Promise<void> {
    const taskId: string = 'libs_' + versionId;
    const resolved: ResolvedVersion | undefined = VersionLoader.resolve(gameDir + '/versions', versionId);
    if (resolved === undefined) {
      Downloads.upsert(taskId, '补全库 ' + versionId, '', '', 0, 0, TASK_FAILED, '版本 JSON 无法解析');
      return;
    }
    Downloads.upsert(taskId, '补全库 ' + versionId, '', gameDir + '/libraries', 0, 0, TASK_RUNNING, '准备中');
    try {
      const libs: LibArtifact[] = VersionMeta.classpathArtifacts(resolved.libraries);
      await VersionInstaller.ensureAll(taskId, '库文件', libs, gameDir + '/libraries');
      const natives: LibArtifact[] = VersionMeta.nativesArtifacts(resolved.libraries);
      await VersionInstaller.ensureAll(taskId, '本机库', natives, gameDir + '/libraries');
      Downloads.upsert(taskId, '补全库 ' + versionId, '', gameDir + '/libraries', 1, 1, TASK_DONE,
        '完成：' + libs.length + ' 个库，' + natives.length + ' 个本机库');
    } catch (e) {
      const err: Error = e as Error;
      Downloads.upsert(taskId, '补全库 ' + versionId, '', '', 0, 0, TASK_FAILED, err.message);
    }
  }

  /** 批量补齐：已存在的直接跳过，最后汇报跳过数 */
  private static async ensureAll(taskId: string, title: string, arts: LibArtifact[], rootDir: string): Promise<void> {
    let skipped: number = 0;
    for (let i = 0; i < arts.length; i++) {
      const dest: string = rootDir + '/' + arts[i].path;
      const exists: boolean = MinecraftService.exists(dest);
      if (exists) {
        skipped++;
        continue;
      }
      const label: string = title + ' ' + (i + 1) + '/' + arts.length;
      Downloads.upsert(taskId, label, arts[i].url, dest, i, arts.length, TASK_RUNNING,
        '进度 ' + (i + 1) + '/' + arts.length + '（跳过 ' + skipped + '）');
      await VersionInstaller.ensureFile(taskId, label, arts[i], rootDir, dest, false);
    }
    if (arts.length > 0 && skipped === arts.length) {
      hilog.info(DOMAIN, TAG, '%{public}s 全部已存在', title);
    }
  }

  /**
   * 确保某个文件就位并校验。
   * isClientJar 用于区分「版本 jar 直接放版本目录」与「库放 libraries/<path>」。
   */
  private static async ensureFile(taskId: string, title: string, art: LibArtifact,
    rootDir: string, dest: string, isClientJar: boolean): Promise<void> {
    const hasUrl: boolean = art.url !== undefined && art.url.length > 0;
    if (MinecraftService.exists(dest)) {
      // 没有下载地址的库由安装器内置提供（如 Forge 的 maven/ 目录），存在即可用
      if (!hasUrl) {
        return;
      }
      if (art.sha1 !== undefined && art.sha1.length > 0) {
        const ok: boolean = await Sha1.verify(dest, art.sha1);
        if (ok) {
          return;
        }
      } else {
        return;
      }
    }
    // 建父目录
    let parent: string = dest;
    const cut: number = dest.lastIndexOf('/');
    if (cut > 0) {
      parent = dest.substring(0, cut);
    }
    MinecraftService.ensureDir(parent);

    if (!hasUrl) {
      throw new Error('该库既没有下载地址、本地也不存在：' + art.path);
    }
    await Downloads.downloadToFile(art.url, dest);

    if (art.sha1 !== undefined && art.sha1.length > 0) {
      const ok: boolean = await Sha1.verify(dest, art.sha1);
      if (!ok) {
        try {
          fs.unlinkSync(dest);
        } catch (e) {
          // 忽略
        }
        throw new Error('SHA-1 校验失败，已删除损坏文件：' + art.path);
      }
    }
    Downloads.upsert(taskId, title, art.url, dest, 1, 1, TASK_RUNNING, '已校验');
  }
}
