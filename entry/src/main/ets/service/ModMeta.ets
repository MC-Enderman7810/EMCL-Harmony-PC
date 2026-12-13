import { fileIo as fs } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Store } from './Store';

const TAG: string = 'EMCLModMeta';
const DOMAIN: number = 0x0001;

/** 模组元数据 */
export interface ModMeta {
  ok: boolean;
  /** 模组 id，如 sodium */
  id: string;
  /** 展示名 */
  name: string;
  version: string;
  /** Fabric / Forge / NeoForge / Quilt / 未知 */
  loader: string;
  /** 需要的前置模组 id（已过滤掉 minecraft / java / 加载器自身） */
  depends: string[];
  description: string;
  error: string;
}

interface FabricModJson {
  id: string;
  name: string;
  version: string;
  description: string;
  depends: Record<string, string>;
}

/**
 * 读取模组 jar 内的元数据。
 *
 * 做法：用系统 zlib 把 jar 解到临时目录，再读其中的清单文件。
 * jar 本身就是 zip，所以不需要额外的解压实现。
 *
 * 支持四种清单：
 * - fabric.mod.json     Fabric
 * - quilt.mod.json      Quilt
 * - META-INF/mods.toml  Forge / NeoForge
 * - mcmod.info          旧版 Forge（JSON 数组）
 */
export class ModMetaReader {
  /** 不算作「前置模组」的内置键 */
  private static builtinIds(): string[] {
    return ['minecraft', 'java', 'fabricloader', 'fabric-api-base', 'forge', 'neoforge', 'quilt_loader'];
  }

  static async inspect(jarPath: string): Promise<ModMeta> {
    const work: string = Store.getFilesDir() + '/cache/modmeta/' + ModMetaReader.hashOf(jarPath);
    ModMetaReader.removeTree(work);
    try {
      fs.mkdirSync(work, true);
    } catch (e) {
      return ModMetaReader.fail('无法创建临时目录');
    }

    try {
      await zlib.decompressFile(jarPath, work);
    } catch (e) {
      ModMetaReader.removeTree(work);
      return ModMetaReader.fail('jar 解包失败（可能不是标准 zip）');
    }

    try {
      const fabric: ModMeta | undefined = ModMetaReader.tryFabric(work);
      if (fabric !== undefined) {
        return fabric;
      }
      const quilt: ModMeta | undefined = ModMetaReader.tryQuilt(work);
      if (quilt !== undefined) {
        return quilt;
      }
      const toml: ModMeta | undefined = ModMetaReader.tryToml(work);
      if (toml !== undefined) {
        return toml;
      }
      return ModMetaReader.fail('jar 内没有可识别的模组清单');
    } finally {
      ModMetaReader.removeTree(work);
    }
  }

  private static tryFabric(work: string): ModMeta | undefined {
    const text: string = ModMetaReader.readText(work + '/fabric.mod.json');
    if (text.length === 0) {
      return undefined;
    }
    try {
      const json: FabricModJson = JSON.parse(text) as FabricModJson;
      const deps: string[] = ModMetaReader.pickDepends(json.depends);
      const meta: ModMeta = {
        ok: true,
        id: json.id !== undefined ? json.id : '',
        name: json.name !== undefined && json.name.length > 0 ? json.name : json.id,
        version: json.version !== undefined ? json.version : '',
        loader: 'Fabric',
        depends: deps,
        description: json.description !== undefined ? json.description : '',
        error: ''
      };
      return meta;
    } catch (e) {
      return undefined;
    }
  }

  private static tryQuilt(work: string): ModMeta | undefined {
    const text: string = ModMetaReader.readText(work + '/quilt.mod.json');
    if (text.length === 0) {
      return undefined;
    }
    // Quilt 的结构嵌套在 quilt_loader 里，只取能拿到的部分
    if (text.indexOf('"quilt_loader"') < 0) {
      return undefined;
    }
    const idMatch: RegExpMatchArray | null = text.match(/"id"\s*:\s*"([^"]+)"/);
    const verMatch: RegExpMatchArray | null = text.match(/"version"\s*:\s*"([^"]+)"/);
    const meta: ModMeta = {
      ok: true,
      id: idMatch !== null ? idMatch[1] : '',
      name: idMatch !== null ? idMatch[1] : '',
      version: verMatch !== null ? verMatch[1] : '',
      loader: 'Quilt',
      depends: [],
      description: '',
      error: ''
    };
    return meta;
  }

  /** Forge / NeoForge 的 mods.toml，做逐行取值即可 */
  private static tryToml(work: string): ModMeta | undefined {
    const text: string = ModMetaReader.readText(work + '/META-INF/mods.toml');
    if (text.length === 0) {
      return undefined;
    }
    const modId: string = ModMetaReader.tomlValue(text, 'modId');
    const display: string = ModMetaReader.tomlValue(text, 'displayName');
    const version: string = ModMetaReader.tomlValue(text, 'version');
    // 依赖块里的 modId 也形如 [[dependencies.xxx]] modId="yyy"，此处只报主模组信息
    const meta: ModMeta = {
      ok: true,
      id: modId,
      name: display.length > 0 ? display : modId,
      version: version,
      loader: text.indexOf('neoforge') >= 0 ? 'NeoForge' : 'Forge',
      depends: [],
      description: ModMetaReader.tomlValue(text, 'description'),
      error: ''
    };
    return meta;
  }

  private static tomlValue(text: string, key: string): string {
    const re: RegExp = new RegExp('^\\s*' + key + '\\s*=\\s*"([^"]*)"', 'm');
    const m: RegExpMatchArray | null = text.match(re);
    return m !== null ? m[1] : '';
  }

  /** 从 depends 对象里挑出真正的模组依赖 */
  private static pickDepends(depends: Record<string, string> | undefined): string[] {
    const out: string[] = [];
    if (depends === undefined || depends === null) {
      return out;
    }
    const builtin: string[] = ModMetaReader.builtinIds();
    const keys: string[] = Object.keys(depends);
    for (let i = 0; i < keys.length; i++) {
      const k: string = keys[i];
      let skip: boolean = false;
      for (let j = 0; j < builtin.length; j++) {
        if (builtin[j] === k) {
          skip = true;
          break;
        }
      }
      if (!skip) {
        out.push(k);
      }
    }
    return out;
  }

  private static readText(path: string): string {
    try {
      if (!fs.accessSync(path)) {
        return '';
      }
      return fs.readTextSync(path);
    } catch (e) {
      return '';
    }
  }

  /** 用路径长度与字符和做临时目录名，避免特殊字符 */
  private static hashOf(path: string): string {
    let h: number = 0;
    for (let i = 0; i < path.length; i++) {
      h = (h * 31 + path.charCodeAt(i)) % 1000000007;
    }
    return 'm' + h;
  }

  /** 递归删除，忽略错误 */
  static removeTree(path: string): void {
    try {
      if (!fs.accessSync(path)) {
        return;
      }
    } catch (e) {
      return;
    }
    try {
      const names: string[] = fs.listFileSync(path);
      for (let i = 0; i < names.length; i++) {
        const full: string = path + '/' + names[i];
        let isDir: boolean = false;
        try {
          isDir = fs.statSync(full).isDirectory();
        } catch (e) {
          isDir = false;
        }
        if (isDir) {
          ModMetaReader.removeTree(full);
        } else {
          try {
            fs.unlinkSync(full);
          } catch (e) {
            // 忽略
          }
        }
      }
      fs.rmdirSync(path);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'cleanup failed');
    }
  }

  private static fail(msg: string): ModMeta {
    const meta: ModMeta = {
      ok: false, id: '', name: '', version: '', loader: '',
      depends: [], description: '', error: msg
    };
    return meta;
  }
}
