import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AssetIndexRef, Library, ResolvedVersion, VersionArguments, VersionFull, VersionMeta } from './VersionMeta';
import { MinecraftService } from './MinecraftService';

const TAG: string = 'EMCLVersionLoader';
const DOMAIN: number = 0x0001;

/**
 * 版本加载：处理 inheritsFrom 继承链。
 *
 * 加载器（Fabric / Quilt / Forge）装的版本只包含增量信息：
 * mainClass 与若干库，其余要从它继承的原版里拿。
 * 不解析这条链，加载器版本的类路径会缺掉原版所有库。
 */
export class VersionLoader {
  /** 读取单层版本 JSON */
  static read(versionsRoot: string, versionId: string): VersionFull | undefined {
    const jsonPath: string = versionsRoot + '/' + versionId + '/' + versionId + '.json';
    if (!MinecraftService.exists(jsonPath)) {
      return undefined;
    }
    try {
      return VersionMeta.parse(fs.readTextSync(jsonPath));
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'parse %{public}s failed', versionId);
      return undefined;
    }
  }

  /** 沿继承链把库合并成一份（父在前，子在后，同名以子为准） */
  static collectLibraries(versionsRoot: string, versionId: string, depth: number): Library[] {
    if (depth > 8) {
      return [];
    }
    const v: VersionFull | undefined = VersionLoader.read(versionsRoot, versionId);
    if (v === undefined) {
      return [];
    }
    const collected: Library[] = [];
    const parentId: string = v.inheritsFrom !== undefined && v.inheritsFrom !== null ? v.inheritsFrom : '';
    if (parentId.length > 0 && parentId !== versionId) {
      const parentLibs: Library[] = VersionLoader.collectLibraries(versionsRoot, parentId, depth + 1);
      for (let i = 0; i < parentLibs.length; i++) {
        collected.push(parentLibs[i]);
      }
    }
    if (v.libraries !== undefined && v.libraries !== null) {
      for (let i = 0; i < v.libraries.length; i++) {
        const lib: Library = v.libraries[i];
        // 同名库以子版本为准：先移除父层同名项
        for (let j = collected.length - 1; j >= 0; j--) {
          if (collected[j].name === lib.name) {
            collected.splice(j, 1);
          }
        }
        collected.push(lib);
      }
    }
    return collected;
  }

  /** 找到链上第一层带 assetIndex 的 */
  static findAssetIndex(versionsRoot: string, versionId: string, depth: number): AssetIndexRef | undefined {
    if (depth > 8) {
      return undefined;
    }
    const v: VersionFull | undefined = VersionLoader.read(versionsRoot, versionId);
    if (v === undefined) {
      return undefined;
    }
    if (v.assetIndex !== undefined && v.assetIndex !== null && v.assetIndex.url !== undefined &&
      v.assetIndex.url.length > 0) {
      return v.assetIndex;
    }
    const parentId: string = v.inheritsFrom !== undefined && v.inheritsFrom !== null ? v.inheritsFrom : '';
    if (parentId.length > 0 && parentId !== versionId) {
      return VersionLoader.findAssetIndex(versionsRoot, parentId, depth + 1);
    }
    return undefined;
  }

  /** 找到链上第一层带 arguments 的 */
  static findArguments(versionsRoot: string, versionId: string, depth: number): VersionArguments | undefined {
    if (depth > 8) {
      return undefined;
    }
    const v: VersionFull | undefined = VersionLoader.read(versionsRoot, versionId);
    if (v === undefined) {
      return undefined;
    }
    if (v.arguments !== undefined && v.arguments !== null) {
      return v.arguments;
    }
    const parentId: string = v.inheritsFrom !== undefined && v.inheritsFrom !== null ? v.inheritsFrom : '';
    if (parentId.length > 0 && parentId !== versionId) {
      return VersionLoader.findArguments(versionsRoot, parentId, depth + 1);
    }
    return undefined;
  }

  /** 找到链上第一层带客户端 jar 的版本，返回其 jar 路径 */
  static findClientJar(versionsRoot: string, versionId: string, depth: number): string {
    if (depth > 8) {
      return '';
    }
    const v: VersionFull | undefined = VersionLoader.read(versionsRoot, versionId);
    if (v === undefined) {
      return '';
    }
    if (v.downloads !== undefined && v.downloads !== null &&
      v.downloads.client !== undefined && v.downloads.client !== null) {
      return versionsRoot + '/' + v.id + '/' + v.id + '.jar';
    }
    const parentId: string = v.inheritsFrom !== undefined && v.inheritsFrom !== null ? v.inheritsFrom : '';
    if (parentId.length > 0 && parentId !== versionId) {
      return VersionLoader.findClientJar(versionsRoot, parentId, depth + 1);
    }
    return '';
  }

  /** 找到链上声明的 Java 主版本 */
  static findJavaMajor(versionsRoot: string, versionId: string, depth: number): number {
    if (depth > 8) {
      return 0;
    }
    const v: VersionFull | undefined = VersionLoader.read(versionsRoot, versionId);
    if (v === undefined) {
      return 0;
    }
    if (v.javaVersion !== undefined && v.javaVersion !== null && v.javaVersion.majorVersion !== undefined &&
      v.javaVersion.majorVersion > 0) {
      return v.javaVersion.majorVersion;
    }
    const parentId: string = v.inheritsFrom !== undefined && v.inheritsFrom !== null ? v.inheritsFrom : '';
    if (parentId.length > 0 && parentId !== versionId) {
      return VersionLoader.findJavaMajor(versionsRoot, parentId, depth + 1);
    }
    return 0;
  }

  /** 解析成可直接用于装配的形态 */
  static resolve(versionsRoot: string, versionId: string): ResolvedVersion | undefined {
    const v: VersionFull | undefined = VersionLoader.read(versionsRoot, versionId);
    if (v === undefined) {
      return undefined;
    }
    const resolved: ResolvedVersion = {
      id: v.id !== undefined && v.id.length > 0 ? v.id : versionId,
      type: v.type !== undefined && v.type.length > 0 ? v.type : 'release',
      mainClass: v.mainClass !== undefined && v.mainClass.length > 0
        ? v.mainClass : 'net.minecraft.client.main.Main',
      assetIndex: VersionLoader.findAssetIndex(versionsRoot, versionId, 0),
      libraries: VersionLoader.collectLibraries(versionsRoot, versionId, 0),
      arguments: VersionLoader.findArguments(versionsRoot, versionId, 0),
      minecraftArguments: v.minecraftArguments !== undefined ? v.minecraftArguments : '',
      clientJarPath: VersionLoader.findClientJar(versionsRoot, versionId, 0),
      javaMajor: VersionLoader.findJavaMajor(versionsRoot, versionId, 0)
    };
    return resolved;
  }
}
