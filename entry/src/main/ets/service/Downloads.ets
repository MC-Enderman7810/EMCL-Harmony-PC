import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  DownloadTask, VersionMetaJson, VersionDownloadRef, TASK_WAITING, TASK_RUNNING, TASK_DONE, TASK_FAILED
} from '../model/Types';
import { MinecraftService } from './MinecraftService';

const TAG: string = 'EMCLDl';
const DOMAIN: number = 0x0001;

export const K_TASKS: string = 'pcl_tasks';

/**
 * 真实下载能力：按官方目录约定把版本 JSON 与客户端 jar 落到磁盘。
 * 任务状态全部写入 AppStorage，界面只需订阅即可。
 */
export class Downloads {
  /** 整体下载一个版本：先 JSON，再 jar */
  static async installVersion(versionId: string, jsonUrl: string, gameDir: string): Promise<void> {
    const taskId: string = 'v_' + versionId;
    Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, '', 0, 0, TASK_RUNNING, '准备中');

    const versionDir: string = gameDir + '/versions/' + versionId;
    if (!MinecraftService.ensureDir(versionDir)) {
      Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, '', 0, 0, TASK_FAILED, '无法创建版本目录');
      return;
    }

    const jsonPath: string = versionDir + '/' + versionId + '.json';
    try {
      const jsonText: string = await Downloads.fetchText(jsonUrl);
      Downloads.writeText(jsonPath, jsonText);
      Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, jsonPath, 0, 0, TASK_RUNNING, '版本 JSON 已保存');

      const meta: VersionMetaJson = JSON.parse(jsonText) as VersionMetaJson;
      if (meta.downloads === undefined || meta.downloads.client === undefined) {
        Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, jsonPath, 0, 0, TASK_DONE,
          '已保存版本 JSON（该版本无客户端 jar，可能是服务端包）');
        return;
      }

      const client: VersionDownloadRef = meta.downloads.client;
      const jarPath: string = versionDir + '/' + versionId + '.jar';
      Downloads.upsert(taskId, '下载 ' + versionId + '.jar', client.url, jarPath,
        0, client.size, TASK_RUNNING, '正在下载客户端');

      const written: number = await Downloads.downloadToFile(client.url, jarPath);
      Downloads.upsert(taskId, '安装 ' + versionId, client.url, jarPath, written, written, TASK_DONE,
        '完成，共 ' + Downloads.mb(written) + ' MB');
      hilog.info(DOMAIN, TAG, 'version %{public}s installed', versionId);
    } catch (e) {
      const err: Error = e as Error;
      Downloads.upsert(taskId, '安装 ' + versionId, jsonUrl, jsonPath, 0, 0, TASK_FAILED, err.message);
      hilog.error(DOMAIN, TAG, 'install %{public}s failed: %{public}s', versionId, err.message);
    }
  }

  /** 文本下载（版本清单等） */
  static async fetchText(url: string): Promise<string> {
    const req: http.HttpRequest = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        connectTimeout: 20000,
        readTimeout: 40000,
        expectDataType: http.HttpDataType.STRING
      };
      const resp: http.HttpResponse = await req.request(url, options);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error('下载失败，HTTP ' + resp.responseCode);
      }
      if (typeof resp.result !== 'string') {
        throw new Error('响应格式异常');
      }
      return resp.result;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      throw new Error(Downloads.explain(err, url));
    } finally {
      req.destroy();
    }
  }

  /** 二进制下载并写入文件，返回字节数 */
  static async downloadToFile(url: string, filePath: string): Promise<number> {
    const req: http.HttpRequest = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        connectTimeout: 20000,
        readTimeout: 120000,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      };
      const resp: http.HttpResponse = await req.request(url, options);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error('下载失败，HTTP ' + resp.responseCode);
      }
      const buf: ArrayBuffer = resp.result as ArrayBuffer;
      if (buf === undefined || buf === null) {
        throw new Error('响应内容为空');
      }
      const file = fs.openSync(filePath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, buf);
      } finally {
        fs.closeSync(file);
      }
      return buf.byteLength;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      throw new Error(Downloads.explain(err, url));
    } finally {
      req.destroy();
    }
  }

  static writeText(filePath: string, text: string): void {
    const file = fs.openSync(filePath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, text);
    } finally {
      fs.closeSync(file);
    }
  }

  /* ---------------- 任务列表 ---------------- */

  /** 写入/更新一条下载任务（供安装器等外部流程复用） */
  static upsert(id: string, title: string, url: string, target: string,
    received: number, total: number, state: number, message: string): void {
    const old: DownloadTask[] | undefined = AppStorage.get<DownloadTask[]>(K_TASKS);
    const list: DownloadTask[] = old !== undefined ? old.slice() : [];
    let index: number = -1;
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === id) {
        index = i;
        break;
      }
    }
    const task: DownloadTask = {
      id: id,
      title: title,
      url: url,
      target: target,
      total: total,
      received: received,
      state: state,
      message: message
    };
    if (index >= 0) {
      list[index] = task;
    } else {
      list.unshift(task);
    }
    AppStorage.setOrCreate<DownloadTask[]>(K_TASKS, list);
  }

  static clearFinished(): void {
    const old: DownloadTask[] | undefined = AppStorage.get<DownloadTask[]>(K_TASKS);
    const list: DownloadTask[] = old !== undefined ? old : [];
    const kept: DownloadTask[] = list.filter((t: DownloadTask) => t.state === TASK_RUNNING || t.state === TASK_WAITING);
    AppStorage.setOrCreate<DownloadTask[]>(K_TASKS, kept);
  }

  private static mb(bytes: number): string {
    return (bytes / 1024 / 1024).toFixed(1);
  }

  private static explain(err: BusinessError, url: string): string {
    if (err.code === 201) {
      return '网络不可用，请检查 WiFi 或移动数据';
    }
    if (err.code === 2300028) {
      return '连接超时：' + url;
    }
    return (err.message !== undefined ? err.message : '下载失败') + '（' + url + '）';
  }
}
