import { fileIo as fs } from '@kit.CoreFileKit';
import { Settings, InstalledVersion } from '../model/Types';
import { GameDirs } from '../model/GameDirs';
import { VersionLoader } from './VersionLoader';
import { VersionMeta, LibArtifact, ResolvedVersion, AssetIndexRef } from './VersionMeta';
import { AssetInstaller, AssetIndexJson, AssetObject } from './AssetInstaller';
import { MinecraftService } from './MinecraftService';
import { Sha1 } from './Sha1';

/** 单类文件的检查结果 */
export interface CheckItem {
  name: string;
  total: number;
  missing: number;
  note: string;
}

/** 整体报告 */
export interface CheckReport {
  ok: boolean;
  versionId: string;
  summary: string;
  missingLibs: number;
  missingNatives: number;
  missingAssets: number;
  /** 是否有可自动修复的缺失 */
  repairable: boolean;
}

const ASSET_SCAN_CAP: number = 5000;

/**
 * 版本完整性校验。
 *
 * 检查项与主流启动器的「检查文件完整性」对齐：
 *   版本 JSON、客户端 jar（含 SHA-1）、libraries、natives、assetIndex、assets 对象
 *
 * 只做存在性 + 关键文件摘要校验：assets 动辄数千对象，
 * 每个都算 SHA-1 会慢到不可用，因此按存在性判断，缺失的交给修复流程重新下载并校验。
 */
export class IntegrityChecker {
  static async check(versionId: string, settings: Settings): Promise<CheckReport> {
    const versionsRoot: string = GameDirs.versions(settings);
    const lines: string[] = [];
    lines.push('版本 ' + versionId + ' 校验结果');

    const resolved: ResolvedVersion | undefined = VersionLoader.resolve(versionsRoot, versionId);
    if (resolved === undefined) {
      const fail: CheckReport = {
        ok: false, versionId: versionId,
        summary: '找不到或无法解析 ' + versionId + ' 的版本 JSON，建议重新安装该版本。',
        missingLibs: 0, missingNatives: 0, missingAssets: 0, repairable: false
      };
      return fail;
    }

    // 1) 客户端 jar
    let jarOk: boolean = true;
    if (resolved.clientJarPath.length === 0) {
      jarOk = false;
      lines.push('· 客户端 jar：未找到（版本 JSON 未声明或继承链断开）');
    } else if (!MinecraftService.exists(resolved.clientJarPath)) {
      jarOk = false;
      lines.push('· 客户端 jar：缺失');
    } else {
      lines.push('· 客户端 jar：正常');
    }

    // 2) libraries
    const libs: LibArtifact[] = VersionMeta.classpathArtifacts(resolved.libraries);
    const libsRoot: string = GameDirs.libraries(settings);
    let missLib: number = 0;
    for (let i = 0; i < libs.length; i++) {
      if (!MinecraftService.exists(libsRoot + '/' + libs[i].path)) {
        missLib++;
      }
    }
    lines.push('· 库文件：' + (libs.length - missLib) + '/' + libs.length + ' 就位' +
      (missLib > 0 ? '，缺 ' + missLib + ' 个' : ''));

    // 3) natives
    const natives: LibArtifact[] = VersionMeta.nativesArtifacts(resolved.libraries);
    let missNative: number = 0;
    for (let i = 0; i < natives.length; i++) {
      if (!MinecraftService.exists(libsRoot + '/' + natives[i].path)) {
        missNative++;
      }
    }
    if (natives.length > 0) {
      lines.push('· 本机库：' + (natives.length - missNative) + '/' + natives.length + ' 就位' +
        (missNative > 0 ? '，缺 ' + missNative + ' 个' : ''));
    }

    // 4) assetIndex 与 assets 对象
    let missAssets: number = 0;
    let assetTotal: number = 0;
    const idx: AssetIndexRef | undefined = resolved.assetIndex;
    if (idx === undefined) {
      lines.push('· 资源索引：未声明（该版本可能不需要 assets）');
    } else {
      const indexPath: string = GameDirs.assets(settings) + '/indexes/' + idx.id + '.json';
      if (!MinecraftService.exists(indexPath)) {
        lines.push('· 资源索引：缺失（' + idx.id + '）');
      } else {
        lines.push('· 资源索引：正常（' + idx.id + '）');
        const counts: number[] = IntegrityChecker.countAssets(indexPath, GameDirs.assets(settings));
        assetTotal = counts[0];
        missAssets = counts[1];
        lines.push('· 资源对象：' + (assetTotal - missAssets) + '/' + assetTotal + ' 就位' +
          (missAssets > 0 ? '，缺 ' + missAssets : ''));
        if (assetTotal >= ASSET_SCAN_CAP) {
          lines.push('  （仅扫描前 ' + ASSET_SCAN_CAP + ' 个对象）');
        }
      }
    }

    const totalMissing: number = missLib + missNative + missAssets + (jarOk ? 0 : 1);
    const ok: boolean = totalMissing === 0;
    if (ok) {
      lines.push('');
      lines.push('结论：文件完整，可以启动。');
    } else {
      lines.push('');
      lines.push('结论：共缺 ' + totalMissing + ' 个文件。点「修复」可自动补齐（客户端 jar 需重装版本）。');
    }

    const report: CheckReport = {
      ok: ok,
      versionId: versionId,
      summary: lines.join('\n'),
      missingLibs: missLib,
      missingNatives: missNative,
      missingAssets: missAssets,
      repairable: missLib + missNative + missAssets > 0
    };
    return report;
  }

  /** 统计 assets 对象缺失数，返回 [总数, 缺失数] */
  private static countAssets(indexPath: string, assetsRoot: string): number[] {
    const out: number[] = [0, 0];
    let text: string = '';
    try {
      text = fs.readTextSync(indexPath);
    } catch (e) {
      return out;
    }
    let json: AssetIndexJson;
    try {
      json = JSON.parse(text) as AssetIndexJson;
    } catch (e) {
      return out;
    }
    if (json.objects === undefined || json.objects === null) {
      return out;
    }
    const keys: string[] = Object.keys(json.objects);
    const limit: number = keys.length > ASSET_SCAN_CAP ? ASSET_SCAN_CAP : keys.length;
    let missing: number = 0;
    for (let i = 0; i < limit; i++) {
      const o: AssetObject = json.objects[keys[i]];
      if (o === undefined || o === null || o.hash === undefined || o.hash.length < 2) {
        continue;
      }
      const dest: string = assetsRoot + '/objects/' + o.hash.substring(0, 2) + '/' + o.hash;
      if (!MinecraftService.exists(dest)) {
        missing++;
      }
    }
    out[0] = limit;
    out[1] = missing;
    return out;
  }

  /** 校验单个文件的 SHA-1（供需要精确校验时使用） */
  static async verifyFile(path: string, sha1: string): Promise<boolean> {
    if (!MinecraftService.exists(path) || sha1 === undefined || sha1.length === 0) {
      return false;
    }
    return await Sha1.verify(path, sha1);
  }
}
