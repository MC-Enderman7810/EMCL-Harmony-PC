import { hilog } from '@kit.PerformanceAnalysisKit';
import { ModHit, ModSearchJson, ModVersion, ModVersionFile, KIND_SHADER } from '../model/ContentTypes';
import { urlEncode } from './Auth';
import { Http, HttpResult } from './Http';

const TAG: string = 'EMCLModrinth';
const DOMAIN: number = 0x0001;
const BASE: string = 'https://api.modrinth.com/v2';

/**
 * Modrinth 公开 API 客户端。
 *
 * 选它而不是 CurseForge，原因很直接：Modrinth 无需 API Key、
 * CDN 直链可直接下载，且允许第三方启动器接入。
 * 官方要求调用方带上可识别的 User-Agent，这里照做。
 */
export class Modrinth {
  private static headers(): Record<string, string> {
    const h: Record<string, string> = {};
    h['Accept'] = 'application/json';
    h['User-Agent'] = 'EMCL/1.0.0 (HarmonyOS launcher; EMCL Harmony Launcher)';
    return h;
  }

  /**
   * 搜索项目。
   * kind: mod / shader；gameVersion 与 loader 只在有值时参与过滤。
   */
  static async search(kind: string, query: string, gameVersion: string, loader: string, offset: number = 0): Promise<ModHit[]> {
    const isShader: boolean = kind === KIND_SHADER;
    const facets: string[] = [];
    facets.push('["project_type:' + (isShader ? 'shader' : 'mod') + '"]');
    // 光影通常声明较宽的版本区间，按精确版本过滤容易把结果筛空，因此只对模组加版本条件
    if (!isShader && gameVersion.length > 0) {
      facets.push('["versions:' + gameVersion + '"]');
    }
    if (!isShader && loader.length > 0) {
      facets.push('["categories:' + loader + '"]');
    }

    let url: string = BASE + '/search?limit=100&index=relevance';
    if (offset > 0) {
      url += '&offset=' + offset.toString();
    }
    if (query.length > 0) {
      url += '&query=' + urlEncode(query);
    }
    url += '&facets=' + urlEncode('[' + facets.join(',') + ']');

    const res: HttpResult = await Http.get(url, Modrinth.headers());
    if (!res.ok) {
      throw new Error(Modrinth.explain(res, '搜索失败'));
    }
    const json: ModSearchJson = JSON.parse(res.body) as ModSearchJson;
    if (json.hits === undefined || json.hits === null) {
      throw new Error('搜索结果格式异常');
    }
    return json.hits;
  }

  /** 取某项目的版本列表，尽量按游戏版本与加载器过滤 */
  static async versions(projectId: string, gameVersion: string, loader: string): Promise<ModVersion[]> {
    let url: string = BASE + '/project/' + urlEncode(projectId) + '/version';
    const params: string[] = [];
    if (gameVersion.length > 0) {
      params.push('game_versions=' + urlEncode('["' + gameVersion + '"]'));
    }
    if (loader.length > 0) {
      params.push('loaders=' + urlEncode('["' + loader + '"]'));
    }
    if (params.length > 0) {
      url += '?' + params.join('&');
    }
    const res: HttpResult = await Http.get(url, Modrinth.headers());
    if (!res.ok) {
      throw new Error(Modrinth.explain(res, '读取版本失败'));
    }
    const list: ModVersion[] = JSON.parse(res.body) as ModVersion[];
    if (list === undefined || list === null) {
      throw new Error('版本列表格式异常');
    }
    return list;
  }

  /** 选主文件：优先 primary，其次第一个 */
  static pickFile(v: ModVersion): ModVersionFile | undefined {
    if (v.files === undefined || v.files === null || v.files.length === 0) {
      return undefined;
    }
    for (let i = 0; i < v.files.length; i++) {
      if (v.files[i].primary) {
        return v.files[i];
      }
    }
    return v.files[0];
  }

  /** 人类可读的下载量 */
  static formatDownloads(n: number): string {
    if (n >= 1000000) {
      return (n / 1000000).toFixed(1) + 'M';
    }
    if (n >= 1000) {
      return (n / 1000).toFixed(1) + 'k';
    }
    return '' + n;
  }

  private static explain(res: HttpResult, prefix: string): string {
    if (res.code === 429) {
      return prefix + '：请求过于频繁，请稍后再试';
    }
    if (res.code === 0) {
      return prefix + '：' + res.error;
    }
    return prefix + '：' + res.error;
  }

  /** 校验地址是否来自 Modrinth CDN，避免把任意 URL 当下载源 */
  static isTrusted(url: string): boolean {
    return url.indexOf('https://cdn.modrinth.com/') === 0 || url.indexOf('https://cdn-raw.modrinth.com/') === 0;
  }

  static log(msg: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', msg);
  }
}
