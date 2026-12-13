import { Account, Settings, InstalledVersion, ACC_THIRD } from '../model/Types';
import { GameDirs } from '../model/GameDirs';
import { JvmOptions } from './JvmOptions';

/**
 * 版本 JSON 的解析与启动参数装配。
 *
 * 两个关键点：
 * 1. 不能再用 `libraries/*` 通配符，必须按 rules 算出真实类路径
 * 2. 要支持两种库表示：Mojang 的 downloads.artifact，以及 Fabric 等加载器的 Maven 坐标
 */

export interface LibArtifact {
  path: string;
  sha1: string;
  size: number;
  url: string;
}

export interface LibDownloads {
  artifact?: LibArtifact;
  classifiers?: Record<string, LibArtifact>;
}

export interface OsRule {
  name?: string;
  arch?: string;
}

export interface LibRule {
  action: string;
  os?: OsRule;
  features?: Record<string, boolean>;
}

export interface Library {
  name: string;
  /** Maven 仓库根地址（Fabric 等加载器的库使用） */
  url?: string;
  /** Maven 风格库自带的校验信息 */
  sha1?: string;
  size?: number;
  downloads?: LibDownloads;
  rules?: LibRule[];
  natives?: Record<string, string>;
}

export interface AssetIndexRef {
  id: string;
  sha1: string;
  size: number;
  totalSize: number;
  url: string;
}

export interface JavaVersionRef {
  component: string;
  majorVersion: number;
}

export interface ArgRule {
  rules?: LibRule[];
  value: string | string[];
}

export interface VersionArguments {
  game: (string | ArgRule)[];
  jvm: (string | ArgRule)[];
}

export interface VersionDownloads {
  client?: LibArtifact;
  server?: LibArtifact;
}

export interface VersionFull {
  id: string;
  type: string;
  mainClass: string;
  assets: string;
  assetIndex: AssetIndexRef;
  downloads: VersionDownloads;
  libraries: Library[];
  arguments?: VersionArguments;
  minecraftArguments?: string;
  javaVersion?: JavaVersionRef;
  /** 加载器版本会指向它所要合并的原版版本 */
  inheritsFrom?: string;
}

/**
 * 解析 inheritsFrom 链之后的结果。
 * 加载器（Fabric 等）只提供增量信息，原版的 libraries / assetIndex / arguments 要从父版本继承。
 */
export interface ResolvedVersion {
  id: string;
  type: string;
  mainClass: string;
  assetIndex: AssetIndexRef | undefined;
  /** 父在前、子在后，同名库以子为准 */
  libraries: Library[];
  arguments: VersionArguments | undefined;
  minecraftArguments: string;
  /** 客户端 jar 的绝对路径：加载器版本本身没有 jar，指向被继承的原版 */
  clientJarPath: string;
  /** 该版本要求的 Java 主版本（8 / 17 / 21），0 表示未声明 */
  javaMajor: number;
}

export class VersionMeta {
  /**
   * HarmonyOS 是 POSIX 系统，Minecraft 的依赖规则里只有 windows / osx / linux，
   * 因此按 linux 取值——这是鸿蒙上跑 Java 版最接近的选项。
   */
  static readonly OS_NAME: string = 'linux';
  static readonly OS_ARCH: string = 'arm64';
  private static readonly DEFAULT_REPO: string = 'https://libraries.minecraft.net/';

  static parse(text: string): VersionFull {
    return JSON.parse(text) as VersionFull;
  }

  /** 规则求值：命中 allow 则允许，命中 disallow 则拒绝；无规则视为允许 */
  static ruleAllows(rules: LibRule[] | undefined): boolean {
    if (rules === undefined || rules === null || rules.length === 0) {
      return true;
    }
    let allowed: boolean = false;
    for (let i = 0; i < rules.length; i++) {
      const r: LibRule = rules[i];
      if (VersionMeta.ruleMatches(r)) {
        allowed = r.action === 'allow';
      }
    }
    return allowed;
  }

  private static ruleMatches(r: LibRule): boolean {
    if (r.os !== undefined && r.os !== null) {
      const name: string = r.os.name !== undefined ? r.os.name : '';
      if (name.length > 0 && name !== VersionMeta.OS_NAME) {
        return false;
      }
      const arch: string = r.os.arch !== undefined ? r.os.arch : '';
      if (arch.length > 0 && arch !== VersionMeta.OS_ARCH) {
        return false;
      }
    }
    // 不开启 demo / 自定义分辨率等可选特性，任何 features 条件都不满足
    if (r.features !== undefined && r.features !== null) {
      return false;
    }
    return true;
  }

  /** Maven 坐标 group:artifact:version[:classifier] 转仓库相对路径 */
  static mavenPath(name: string): string {
    if (name === undefined || name === null || name.length === 0) {
      return '';
    }
    const parts: string[] = name.split(':');
    if (parts.length < 3) {
      return '';
    }
    const group: string = parts[0].replace(/\./g, '/');
    const artifact: string = parts[1];
    const version: string = parts[2];
    let file: string = artifact + '-' + version;
    if (parts.length >= 4 && parts[3].length > 0) {
      file += '-' + parts[3];
    }
    return group + '/' + artifact + '/' + version + '/' + file + '.jar';
  }

  private static joinUrl(base: string, rel: string): string {
    const b: string = base.endsWith('/') ? base : base + '/';
    return b + rel;
  }

  /** 参与的类路径库（含 Maven 风格） */
  static classpathArtifacts(libs: Library[]): LibArtifact[] {
    const out: LibArtifact[] = [];
    for (let i = 0; i < libs.length; i++) {
      const lib: Library = libs[i];
      if (!VersionMeta.ruleAllows(lib.rules)) {
        continue;
      }
      if (lib.downloads !== undefined && lib.downloads !== null) {
        const art: LibArtifact | undefined = lib.downloads.artifact;
        if (art !== undefined && art !== null && art.path !== undefined && art.path.length > 0) {
          out.push(art);
          continue;
        }
      }
      // Fabric / Quilt 这类加载器不给 downloads，只给 Maven 坐标
      const rel: string = VersionMeta.mavenPath(lib.name);
      if (rel.length === 0) {
        continue;
      }
      const base: string = lib.url !== undefined && lib.url.length > 0 ? lib.url : VersionMeta.DEFAULT_REPO;
      const art: LibArtifact = {
        path: rel,
        sha1: lib.sha1 !== undefined ? lib.sha1 : '',
        size: lib.size !== undefined ? lib.size : 0,
        url: VersionMeta.joinUrl(base, rel)
      };
      out.push(art);
    }
    return out;
  }

  /** natives 库：按当前平台的 classifier 取 */
  static nativesArtifacts(libs: Library[]): LibArtifact[] {
    const out: LibArtifact[] = [];
    for (let i = 0; i < libs.length; i++) {
      const lib: Library = libs[i];
      if (!VersionMeta.ruleAllows(lib.rules)) {
        continue;
      }
      if (lib.natives === undefined || lib.natives === null) {
        continue;
      }
      const key: string | undefined = lib.natives[VersionMeta.OS_NAME];
      if (key === undefined || key === null || key.length === 0) {
        continue;
      }
      if (lib.downloads === undefined || lib.downloads === null) {
        continue;
      }
      const classifiers: Record<string, LibArtifact> | undefined = lib.downloads.classifiers;
      if (classifiers === undefined || classifiers === null) {
        continue;
      }
      const art: LibArtifact | undefined = classifiers[key];
      if (art !== undefined && art !== null && art.path !== undefined && art.path.length > 0) {
        out.push(art);
      }
    }
    return out;
  }

  /** 真实类路径：所有库 jar + 客户端 jar（库目录是全局共享的） */
  static classpathPaths(r: ResolvedVersion, librariesRoot: string): string[] {
    const libs: LibArtifact[] = VersionMeta.classpathArtifacts(r.libraries);
    const out: string[] = [];
    for (let i = 0; i < libs.length; i++) {
      out.push(librariesRoot + '/' + libs[i].path);
    }
    if (r.clientJarPath.length > 0) {
      out.push(r.clientJarPath);
    }
    return out;
  }

  /**
   * 装配完整启动命令。
   *
   * 类路径分隔符用 `;`（Windows 习惯）——本机暂无 JRE 时，
   * 这条命令的实际用途是复制到电脑执行；接入原生 JRE 后需按目标改成 `:`。
   */
  static buildCommand(acc: Account, version: InstalledVersion, settings: Settings, r: ResolvedVersion): string {
    // 库与资源是全局共享的；游戏目录按版本隔离决定
    const librariesRoot: string = GameDirs.libraries(settings);
    const assetsRoot: string = GameDirs.assets(settings);
    const instanceDir: string = GameDirs.instance(settings, version.id);
    const nativesDir: string = version.dir + '/natives';
    const assetIndexId: string = r.assetIndex !== undefined && r.assetIndex !== null ? r.assetIndex.id : version.id;
    const cp: string = VersionMeta.classpathPaths(r, librariesRoot).join(';');

    const vars: Record<string, string> = {};
    vars['auth_player_name'] = acc.name;
    vars['version_name'] = version.id;
    vars['game_directory'] = instanceDir;
    vars['assets_root'] = assetsRoot;
    vars['assets_index_name'] = assetIndexId;
    vars['auth_uuid'] = acc.uuid.replace(/-/g, '');
    vars['auth_access_token'] = acc.accessToken.length > 0 ? acc.accessToken : '0';
    vars['user_type'] = acc.kind === ACC_THIRD ? 'mojang' : (acc.kind === 1 ? 'msa' : 'legacy');
    vars['version_type'] = r.type !== undefined && r.type.length > 0 ? r.type : 'release';
    vars['natives_directory'] = nativesDir;
    vars['classpath'] = cp;
    vars['launcher_name'] = 'EMCL';
    vars['launcher_version'] = '1.0.0';

    let jvm: string[] = VersionMeta.argValues(r.arguments !== undefined ? r.arguments.jvm : undefined);
    if (jvm.length === 0) {
      jvm = VersionMeta.defaultJvmArgs(settings, nativesDir, cp);
    } else {
      // 官方模板只有 -D/-cp 一类参数，没有 -Xmx/-Xms 与 GC；
      // 把用户设置注入到模板前面，模板里若再出现同名参数则以模板为准
      const userArgs: string[] = JvmOptions.build(settings);
      for (let i = userArgs.length - 1; i >= 0; i--) {
        jvm.unshift(userArgs[i]);
      }
    }
    if (acc.kind === ACC_THIRD && acc.server.length > 0) {
      jvm = VersionMeta.withThirdParty(jvm, acc.server);
    }

    let game: string[] = VersionMeta.argValues(r.arguments !== undefined ? r.arguments.game : undefined);
    if (game.length === 0) {
      game = VersionMeta.defaultGameArgs();
    }

    const parts: string[] = [];
    parts.push('java');
    for (let i = 0; i < jvm.length; i++) {
      parts.push(VersionMeta.subst(jvm[i], vars));
    }
    parts.push(r.mainClass !== undefined && r.mainClass.length > 0 ? r.mainClass : 'net.minecraft.client.main.Main');
    for (let i = 0; i < game.length; i++) {
      parts.push(VersionMeta.subst(game[i], vars));
    }
    return parts.join(' ');
  }

  private static argValues(list: (string | ArgRule)[] | undefined): string[] {
    const out: string[] = [];
    if (list === undefined || list === null) {
      return out;
    }
    for (let i = 0; i < list.length; i++) {
      const item: string | ArgRule = list[i];
      if (typeof item === 'string') {
        out.push(item);
      } else {
        const rule: ArgRule = item as ArgRule;
        if (!VersionMeta.ruleAllows(rule.rules)) {
          continue;
        }
        if (typeof rule.value === 'string') {
          out.push(rule.value);
        } else {
          const arr: string[] = rule.value as string[];
          for (let j = 0; j < arr.length; j++) {
            out.push(arr[j]);
          }
        }
      }
    }
    return out;
  }

  private static defaultJvmArgs(settings: Settings, nativesDir: string, cp: string): string[] {
    // 内存 / GC / 自定义参数统一由 JvmOptions 产出，保证界面所见即实际所传
    const out: string[] = JvmOptions.build(settings);
    out.push('-Djava.library.path=' + nativesDir);
    out.push('-Dminecraft.launcher.brand=EMCL');
    out.push('-Dminecraft.launcher.version=1.0.0');
    out.push('-cp');
    out.push(cp);
    return out;
  }

  private static defaultGameArgs(): string[] {
    return [
      '--username', '${auth_player_name}',
      '--version', '${version_name}',
      '--gameDir', '${game_directory}',
      '--assetsDir', '${assets_root}',
      '--assetIndex', '${assets_index_name}',
      '--uuid', '${auth_uuid}',
      '--accessToken', '${auth_access_token}',
      '--userType', '${user_type}',
      '--versionType', '${version_type}'
    ];
  }

  private static withThirdParty(jvm: string[], server: string): string[] {
    const out: string[] = [];
    out.push('-javaagent:authlib-injector.jar=' + server);
    for (let i = 0; i < jvm.length; i++) {
      out.push(jvm[i]);
    }
    out.push('-Dminecraft.api.auth.host=' + server);
    out.push('-Dminecraft.api.account.host=' + server);
    out.push('-Dminecraft.api.session.host=' + server);
    out.push('-Dminecraft.api.services.host=' + server);
    return out;
  }

  private static subst(template: string, vars: Record<string, string>): string {
    let out: string = template;
    const keys: string[] = Object.keys(vars);
    for (let i = 0; i < keys.length; i++) {
      const token: string = '${' + keys[i] + '}';
      if (out.indexOf(token) >= 0) {
        out = out.replace(token, vars[keys[i]]);
      }
    }
    return out;
  }
}
