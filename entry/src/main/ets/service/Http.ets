import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'EMCLHttp';
const DOMAIN: number = 0x0001;

export class HttpResult {
  ok: boolean = false;
  code: number = 0;
  body: string = '';
  error: string = '';

  constructor(ok: boolean, code: number, body: string, error: string) {
    this.ok = ok;
    this.code = code;
    this.body = body;
    this.error = error;
  }
}

/**
 * 极简 HTTP 封装，全部返回 HttpResult，不抛异常，
 * 让上层可以用统一的分支处理失败。
 */
export class Http {
  static async get(url: string, headers: Record<string, string>): Promise<HttpResult> {
    return Http.send(url, http.RequestMethod.GET, '', headers, '');
  }

  static async postJson(url: string, body: string, headers: Record<string, string>): Promise<HttpResult> {
    return Http.send(url, http.RequestMethod.POST, body, headers, 'application/json');
  }

  static async postForm(url: string, body: string, headers: Record<string, string>): Promise<HttpResult> {
    return Http.send(url, http.RequestMethod.POST, body, headers, 'application/x-www-form-urlencoded');
  }

  private static async send(url: string, method: http.RequestMethod, body: string,
    headers: Record<string, string>, contentType: string): Promise<HttpResult> {
    const request: http.HttpRequest = http.createHttp();
    try {
      const header: Record<string, string> = {};
      header['Accept'] = '*/*';
      if (contentType.length > 0) {
        header['Content-Type'] = contentType;
      }
      const keys: string[] = Object.keys(headers);
      for (let i = 0; i < keys.length; i++) {
        header[keys[i]] = headers[keys[i]];
      }

      const options: http.HttpRequestOptions = {
        method: method,
        header: header,
        connectTimeout: 20000,
        readTimeout: 30000,
        expectDataType: http.HttpDataType.STRING
      };
      if (body.length > 0) {
        options.extraData = body;
      }

      const resp: http.HttpResponse = await request.request(url, options);
      let text: string = '';
      if (typeof resp.result === 'string') {
        text = resp.result;
      } else if (resp.result !== undefined && resp.result !== null) {
        text = JSON.stringify(resp.result);
      }
      logRequest(url, resp.responseCode, text.length);
      const ok: boolean = resp.responseCode >= 200 && resp.responseCode < 300;
      return new HttpResult(ok, resp.responseCode, text, ok ? '' : Http.describeError(resp.responseCode, text));
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'request failed %{public}s code=%{public}d', url, err.code);
      return new HttpResult(false, 0, '', Http.describeException(err, url));
    } finally {
      request.destroy();
    }
  }

  private static describeError(code: number, body: string): string {
    const snippet: string = body.length > 300 ? body.substring(0, 300) + '…' : body;
    return 'HTTP ' + code + (snippet.length > 0 ? '：' + snippet : '');
  }

  private static describeException(err: BusinessError, url: string): string {
    const msg: string = err.message ? err.message : '网络请求失败';
    if (err.code === 201) {
      return '网络不可用，请检查 WiFi 或移动数据';
    }
    if (err.code === 2300028) {
      return '请求超时，请检查网络后重试';
    }
    return msg + '（' + url + '）';
  }
}

function logRequest(url: string, code: number, len: number): void {
  hilog.debug(DOMAIN, TAG, 'request %{public}s -> %{public}d, %{public}d bytes', url, code, len);
}
