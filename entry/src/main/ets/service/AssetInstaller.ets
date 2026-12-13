import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AssetIndexRef } from './VersionMeta';
import { Downloads } from './Downloads';
import { Sha1 } from './Sha1';
import { MinecraftService } from './MinecraftService';
import { TASK_RUNNING, TASK_DONE, TASK_FAILED } from '../model/Types';

const TAG: string = 'EMCLAssets';
const DOMAIN: number = 0x0001;
const RES_BASE: string = 'https://resources.download.minecraft.net/';
/** 并发数：太高会被 Mojang 限流，太低在数千个对象上会非常慢 */
const CONCURRENCY: number = 4;

export interface AssetObject {
  hash: string;
  size: number;
}

export interface AssetIndexJson {
  objects: Record<string, AssetObject>;
  virtual?: boolean;
  map_to_resources?: boolean;
}

interface AssetEntry {
  name: string;
  hash: string;
  size: number;
}

/**
 * assets 资源下载：语言文件、音效、贴图等，通常有数千个对象。
 *
 * 设计上单独成一个动作（「补全资源文件」），不塞进版本安装里——
 * 否则点一次下载要等十几分钟，用户会以为卡死。
 *
 * 组织方式与官方启动器一致：
 *   assets/indexes/{indexId}.json     资源索引
 *   assets/objects/{hash前2位}/{hash}  按内容寻址的对象
 */
export class AssetInstaller {
  static async ensureAssets(versionId: string, gameDir: string, index: AssetIndexRef | undefined): Promise<void> {
    const taskId: string = 'assets_' + versionId;
    const assetsRoot: string = gameDir + '/assets';

    if (index === undefined || index === null ||
      index.url === undefined || index.url.length === 0) {
      Downloads.upsert(taskId, '资源文件 ' + versionId, '', '', 0, 0, TASK_FAILED,
        '该版本没有 assetIndex，可能是服务端包或版本 JSON 不完整');
      return;
    }

    const indexId: string = index.id !== undefined && index.id.length > 0
      ? index.id : versionId;
    const indexDir: string = assetsRoot + '/indexes';
    MinecraftService.ensureDir(indexDir);
    const indexPath: string = indexDir + '/' + indexId + '.json';

    Downloads.upsert(taskId, '资源索引 ' + indexId, index.url, indexPath, 0, 0, TASK_RUNNING, '获取索引');
    let indexText: string = '';
    try {
      if (MinecraftService.exists(indexPath) && index.sha1 !== undefined && index.sha1.length > 0) {
        const ok: boolean = await Sha1.verify(indexPath, index.sha1);
        if (ok) {
          indexText = fs.readTextSync(indexPath);
        }
      }
      if (indexText.length === 0) {
        indexText = await Downloads.fetchText(index.url);
        Downloads.writeText(indexPath, indexText);
        if (index.sha1 !== undefined && index.sha1.length > 0) {
          const ok: boolean = await Sha1.verify(indexPath, index.sha1);
          if (!ok) {
            throw new Error('资源索引 SHA-1 校验失败');
          }
        }
      }
    } catch (e) {
      const err: Error = e as Error;
      Downloads.upsert(taskId, '资源索引 ' + indexId, index.url, indexPath, 0, 0, TASK_FAILED, err.message);
      return;
    }

    let idx: AssetIndexJson;
    try {
      idx = JSON.parse(indexText) as AssetIndexJson;
    } catch (e) {
      Downloads.upsert(taskId, '资源索引 ' + indexId, '', indexPath, 0, 0, TASK_FAILED, '索引格式无法解析');
      return;
    }
    if (idx.objects === undefined || idx.objects === null) {
      Downloads.upsert(taskId, '资源索引 ' + indexId, '', indexPath, 0, 0, TASK_FAILED, '索引里没有 objects');
      return;
    }

    const keys: string[] = Object.keys(idx.objects);
    const entries: AssetEntry[] = [];
    for (let i = 0; i < keys.length; i++) {
      const o: AssetObject = idx.objects[keys[i]];
      if (o === undefined || o === null || o.hash === undefined || o.hash.length < 2) {
        continue;
      }
      const entry: AssetEntry = { name: keys[i], hash: o.hash, size: o.size };
      entries.push(entry);
    }

    const total: number = entries.length;
    let failed: number = 0;
    Downloads.upsert(taskId, '资源文件 ' + versionId, '', assetsRoot, 0, total, TASK_RUNNING,
      '共 ' + total + ' 个对象');

    for (let i = 0; i < total; i += CONCURRENCY) {
      const upper: number = Math.min(i + CONCURRENCY, total);
      const batch: Promise<boolean>[] = [];
      for (let j = i; j < upper; j++) {
        batch.push(AssetInstaller.one(assetsRoot, entries[j]));
      }
      const results: boolean[] = await Promise.all(batch);
      for (let k = 0; k < results.length; k++) {
        if (!results[k]) {
          failed++;
        }
      }
      Downloads.upsert(taskId, '资源文件 ' + versionId, '', assetsRoot, upper, total, TASK_RUNNING,
        upper + '/' + total + (failed > 0 ? '，失败 ' + failed : ''));
    }

    let note: string = '完成：' + total + ' 个对象';
    if (failed > 0) {
      note += '，失败 ' + failed + '（可再点一次重试）';
    }
    if (idx.virtual === true || idx.map_to_resources === true) {
      note += '；该版本使用旧版虚拟资源布局，未做额外复制';
    }
    Downloads.upsert(taskId, '资源文件 ' + versionId, '', assetsRoot, total, total,
      failed > 0 ? TASK_FAILED : TASK_DONE, note);
    hilog.info(DOMAIN, TAG, 'assets done: %{public}d objects, %{public}d failed', total, failed);
  }

  /** 单个对象：已存在且大小一致视为就绪，否则下载并按 hash 校验 */
  private static async one(assetsRoot: string, e: AssetEntry): Promise<boolean> {
    const prefix: string = e.hash.substring(0, 2);
    const dir: string = assetsRoot + '/objects/' + prefix;
    const dest: string = dir + '/' + e.hash;

    if (MinecraftService.exists(dest)) {
      try {
        if (fs.statSync(dest).size === e.size) {
          return true;
        }
      } catch (err) {
        // 大小读不到就走重下
      }
    }

    MinecraftService.ensureDir(dir);
    try {
      await Downloads.downloadToFile(RES_BASE + prefix + '/' + e.hash, dest);
      const ok: boolean = await Sha1.verify(dest, e.hash);
      if (!ok) {
        try {
          fs.unlinkSync(dest);
        } catch (err) {
          // 忽略
        }
        return false;
      }
      return true;
    } catch (err) {
      return false;
    }
  }
}
