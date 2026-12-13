import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ContentFile, KIND_MOD, KIND_SHADER, KIND_RESOURCEPACK } from '../model/ContentTypes';
import { MinecraftService } from './MinecraftService';

const TAG: string = 'EMCLContent';
const DOMAIN: number = 0x0001;

/**
 * 模组、光影与资源包的本地管理。
 *
 * 目录约定与主流启动器一致：
 * - 模组：{gameDir}/mods/*.jar，禁用时重命名为 *.jar.disabled
 * - 光影：{gameDir}/shaderpacks/*.zip，禁用时重命名为 *.zip.disabled
 * - 资源包：{gameDir}/resourcepacks/*.zip，禁用时重命名为 *.zip.disabled
 *
 * 禁用采用「改后缀」而不是挪目录，是因为加载器会忽略带 .disabled
 * 后缀的文件，这样切换开关不需要移动大文件，也不会有半途失败残留。
 */
export class ContentManager {
  /** mods / shaderpacks / resourcepacks */
  static dirFor(kind: string, gameDir: string): string {
    if (kind === KIND_SHADER) {
      return gameDir + '/shaderpacks';
    }
    if (kind === KIND_RESOURCEPACK) {
      return gameDir + '/resourcepacks';
    }
    return gameDir + '/mods';
  }

  private static mainExt(kind: string): string {
    return kind === KIND_MOD ? '.jar' : '.zip';
  }

  /** 列出目录下所有内容文件，启用与禁用都算 */
  static list(kind: string, gameDir: string): ContentFile[] {
    const out: ContentFile[] = [];
    const dir: string = ContentManager.dirFor(kind, gameDir);
    if (!MinecraftService.exists(dir)) {
      return out;
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'list %{public}s failed', dir);
      return out;
    }
    const ext: string = ContentManager.mainExt(kind);
    for (let i = 0; i < names.length; i++) {
      const filename: string = names[i];
      const lower: string = filename.toLowerCase();
      const isEnabled: boolean = lower.endsWith(ext);
      const isDisabled: boolean = lower.endsWith(ext + '.disabled');
      if (!isEnabled && !isDisabled) {
        continue;
      }
      const path: string = dir + '/' + filename;
      let size: number = 0;
      try {
        size = fs.statSync(path).size;
      } catch (e) {
        size = 0;
      }
      const item: ContentFile = {
        name: ContentManager.displayName(filename, ext),
        filename: filename,
        path: path,
        size: size,
        enabled: isEnabled
      };
      out.push(item);
    }
    // 启用的排前面，再按名字排
    out.sort((a: ContentFile, b: ContentFile): number => {
      if (a.enabled !== b.enabled) {
        return a.enabled ? -1 : 1;
      }
      return a.name.localeCompare(b.name);
    });
    return out;
  }

  /** 去掉 .disabled 与扩展名，得到展示名 */
  private static displayName(filename: string, ext: string): string {
    let n: string = filename;
    const lower: string = n.toLowerCase();
    if (lower.endsWith(ext + '.disabled')) {
      n = n.substring(0, n.length - (ext.length + '.disabled'.length));
    } else if (lower.endsWith(ext)) {
      n = n.substring(0, n.length - ext.length);
    }
    return n;
  }

  /** 启用 / 禁用：靠改名实现，返回操作后的启用状态 */
  static toggle(item: ContentFile, kind: string): boolean {
    const ext: string = ContentManager.mainExt(kind);
    const newPath: string = item.enabled
      ? item.path + '.disabled'
      : item.path.substring(0, item.path.length - '.disabled'.length);
    try {
      fs.renameSync(item.path, newPath);
      return !item.enabled;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'toggle %{public}s failed', item.filename);
      return item.enabled;
    }
  }

  /** 删除文件 */
  static remove(item: ContentFile): boolean {
    try {
      fs.unlinkSync(item.path);
      return true;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'remove %{public}s failed', item.filename);
      return false;
    }
  }

  /** 确保目录存在并返回目标路径 */
  static prepareTarget(kind: string, gameDir: string, filename: string): string {
    const dir: string = ContentManager.dirFor(kind, gameDir);
    MinecraftService.ensureDir(dir);
    return dir + '/' + ContentManager.safeName(filename);
  }

  /** 清理文件名里的路径穿越字符，防止写入到目录外 */
  private static safeName(name: string): string {
    let n: string = name.replace(/\\/g, '/');
    const slash: number = n.lastIndexOf('/');
    if (slash >= 0) {
      n = n.substring(slash + 1);
    }
    n = n.replace(/:/g, '_');
    n = n.replace(/\*/g, '_');
    n = n.replace(/\?/g, '_');
    n = n.replace(/"/g, '_');
    n = n.replace(/</g, '_');
    n = n.replace(/>/g, '_');
    n = n.replace(/\|/g, '_');
    if (n.length === 0) {
      n = 'unnamed' + ContentManager.mainExt(KIND_MOD);
    }
    return n;
  }
}
