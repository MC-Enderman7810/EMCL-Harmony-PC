import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  Account, ACC_MICROSOFT, ACC_OFFLINE, ACC_THIRD,
  MsTokenJson, XblJson, McLoginJson, McProfileJson, McSkin,
  YggAuthenticateJson, YggProfile, YggMetaJson
} from '../model/Types';
import { Utf8, toHex, formatUuid } from '../utils/Text';
import { Http, HttpResult } from './Http';

const TAG: string = 'EMCLAuth';
const DOMAIN: number = 0x0001;

/** 微软公开客户端 id（Minecraft Launcher 使用的那个，无需自行注册即可走网页登录） */
export const DEFAULT_MS_CLIENT_ID: string = '00000000402b5328';
const LIVE_AUTHORIZE: string = 'https://login.live.com/oauth20_authorize.srf';
const LIVE_TOKEN: string = 'https://login.live.com/oauth20_token.srf';
const LIVE_REDIRECT: string = 'https://login.live.com/oauth20_desktop.srf';
const LIVE_SCOPE: string = 'XboxLive.signin offline_access';
const XBL_AUTH: string = 'https://user.auth.xboxlive.com/user/authenticate';
const XSTS_AUTH: string = 'https://xsts.auth.xboxlive.com/xsts/authorize';
const MC_LOGIN: string = 'https://api.minecraftservices.com/authentication/login_with_xbox';
const MC_PROFILE: string = 'https://api.minecraftservices.com/minecraft/profile';

/** 自定义 URL 编码，避免依赖运行环境对全局函数的支持差异 */
export function urlEncode(input: string): string {
  return encodeURIComponent(input);
}

/** 生成 32 位十六进制随机串，用作 clientToken */
export function randomHex(len: number): string {
  const digits: string = '0123456789abcdef';
  let s: string = '';
  for (let i = 0; i < len; i++) {
    s += digits.charAt(Math.floor(Math.random() * 16));
  }
  return s;
}

/**
 * 离线登录。
 *
 * 必须与 Java 端 UUID.nameUUIDFromBytes 完全一致，否则离线账户进入服务器
 * 会被判定为不同玩家。算法：MD5("OfflinePlayer:" + name)，然后
 * 把 byte6 置为版本号 3、byte8 置为 IETF 变体。
 */
export class OfflineAuth {
  static async create(name: string): Promise<Account> {
    const trimmed: string = name.trim();
    if (trimmed.length === 0) {
      throw new Error('请输入玩家名');
    }
    if (trimmed.length > 16) {
      throw new Error('玩家名不能超过 16 个字符');
    }
    const uuid: string = await OfflineAuth.uuidOf(trimmed);
    const acc: Account = {
      id: 'offline_' + randomHex(12),
      kind: ACC_OFFLINE,
      name: trimmed,
      uuid: uuid,
      accessToken: '',
      refreshToken: '',
      server: '',
      expiresAt: 0,
      skinModel: 'steve',
      avatarSeed: trimmed
    };
    return acc;
  }

  static async uuidOf(name: string): Promise<string> {
    const md: cryptoFramework.Md = cryptoFramework.createMd('MD5');
    const payload: Uint8Array = Utf8.encode('OfflinePlayer:' + name);
    const blob: cryptoFramework.DataBlob = { data: payload };
    await md.update(blob);
    const out: cryptoFramework.DataBlob = await md.digest();
    const b: Uint8Array = out.data;
    b[6] = (b[6] & 0x0F) | 0x30;
    b[8] = (b[8] & 0x3F) | 0x80;
    return formatUuid(toHex(b));
  }
}

/**
 * 微软账户登录。
 *
 * 链路：授权码 -> Live Token -> Xbox Live -> XSTS -> Minecraft Services -> Profile。
 * 任何一跳失败都抛出带中文说明的 Error，由 UI 直接展示。
 */
export class MsAuth {
  /** 拼出网页授权地址，交给内置浏览器打开 */
  static authorizeUrl(clientId: string): string {
    const id: string = clientId.length > 0 ? clientId : DEFAULT_MS_CLIENT_ID;
    return LIVE_AUTHORIZE +
      '?client_id=' + urlEncode(id) +
      '&response_type=code' +
      '&scope=' + urlEncode(LIVE_SCOPE) +
      '&redirect_uri=' + urlEncode(LIVE_REDIRECT) +
      '&prompt=select_account';
  }

  /** 从回调地址中提取 code */
  static extractCode(callbackUrl: string): string {
    if (callbackUrl.indexOf('code=') < 0) {
      return '';
    }
    const after: string = callbackUrl.substring(callbackUrl.indexOf('code=') + 5);
    let end: number = after.length;
    const amp: number = after.indexOf('&');
    if (amp >= 0) {
      end = amp;
    }
    return decodeURIComponent(after.substring(0, end));
  }

  /** 用授权码换 Live token，再走完整认证链拿到 Minecraft 账户 */
  static async loginWithCode(code: string, clientId: string): Promise<Account> {
    const id: string = clientId.length > 0 ? clientId : DEFAULT_MS_CLIENT_ID;
    const token: MsTokenJson = await MsAuth.exchangeCode(code, id);
    return MsAuth.completeChain(token, id);
  }

  /** access_token 失效时用 refresh_token 续期 */
  static async refresh(acc: Account, clientId: string): Promise<Account> {
    const id: string = clientId.length > 0 ? clientId : DEFAULT_MS_CLIENT_ID;
    if (acc.refreshToken.length === 0) {
      throw new Error('登录凭据已失效，请重新登录微软账户');
    }
    const body: string = 'client_id=' + urlEncode(id) +
      '&grant_type=refresh_token' +
      '&refresh_token=' + urlEncode(acc.refreshToken) +
      '&redirect_uri=' + urlEncode(LIVE_REDIRECT) +
      '&scope=' + urlEncode(LIVE_SCOPE);
    const res: HttpResult = await Http.postForm(LIVE_TOKEN, body, MsAuth.formHeaders());
    if (!res.ok) {
      throw new Error('微软凭据续期失败：' + res.error);
    }
    const token: MsTokenJson = JSON.parse(res.body) as MsTokenJson;
    return MsAuth.completeChain(token, id);
  }

  private static formHeaders(): Record<string, string> {
    const h: Record<string, string> = {};
    h['Content-Type'] = 'application/x-www-form-urlencoded';
    return h;
  }

  private static async exchangeCode(code: string, clientId: string): Promise<MsTokenJson> {
    const body: string = 'client_id=' + urlEncode(clientId) +
      '&code=' + urlEncode(code) +
      '&grant_type=authorization_code' +
      '&redirect_uri=' + urlEncode(LIVE_REDIRECT) +
      '&scope=' + urlEncode(LIVE_SCOPE);
    const res: HttpResult = await Http.postForm(LIVE_TOKEN, body, MsAuth.formHeaders());
    if (!res.ok) {
      throw new Error('换取微软令牌失败：' + res.error);
    }
    const token: MsTokenJson = JSON.parse(res.body) as MsTokenJson;
    if (token.access_token === undefined || token.access_token.length === 0) {
      throw new Error('微软未返回有效令牌');
    }
    return token;
  }

  /** Live token -> XBL -> XSTS -> MC -> Profile */
  private static async completeChain(token: MsTokenJson, clientId: string): Promise<Account> {
    const xbl: XblJson = await MsAuth.xblAuthenticate(token.access_token);
    const uhs: string = MsAuth.pickUhs(xbl);
    const xsts: XblJson = await MsAuth.xstsAuthorize(xbl.Token);
    const mc: McLoginJson = await MsAuth.minecraftLogin(uhs, xsts.Token);
    const profile: McProfileJson = await MsAuth.profile(mc.access_token);

    let model: string = 'steve';
    if (profile.skins !== undefined && profile.skins !== null && profile.skins.length > 0) {
      const first: McSkin = profile.skins[0];
      if (first.variant === 'slim') {
        model = 'slim';
      }
    }

    const acc: Account = {
      id: 'ms_' + randomHex(12),
      kind: ACC_MICROSOFT,
      name: profile.name,
      uuid: formatUuid(profile.id),
      accessToken: mc.access_token,
      refreshToken: token.refresh_token,
      server: '',
      // MC 令牌通常 24 小时有效，提前 1 分钟视为过期
      expiresAt: Date.now() + (mc.expires_in - 60) * 1000,
      skinModel: model,
      avatarSeed: profile.name
    };
    return acc;
  }

  private static pickUhs(xbl: XblJson): string {
    if (xbl.DisplayClaims !== undefined && xbl.DisplayClaims.xui !== undefined &&
      xbl.DisplayClaims.xui.length > 0) {
      return xbl.DisplayClaims.xui[0].uhs;
    }
    throw new Error('Xbox Live 未返回用户标识');
  }

  private static async xblAuthenticate(msAccessToken: string): Promise<XblJson> {
    const body: string = '{"Properties":{"AuthMethod":"RPS","SiteName":"user.auth.xboxlive.com",' +
      '"RpsTicket":"' + msAccessToken + '"},"RelyingParty":"http://auth.xboxlive.com","TokenType":"JWT"}';
    const h: Record<string, string> = {};
    h['Content-Type'] = 'application/json';
    h['Accept'] = 'application/json';
    const res: HttpResult = await Http.postJson(XBL_AUTH, body, h);
    if (!res.ok) {
      throw new Error('Xbox Live 认证失败：' + res.error);
    }
    return JSON.parse(res.body) as XblJson;
  }

  private static async xstsAuthorize(xblToken: string): Promise<XblJson> {
    const body: string = '{"Properties":{"SandboxId":"RETAIL","UserTokens":["' + xblToken + '"]},' +
      '"RelyingParty":"rp://api.minecraftservices.com/","TokenType":"JWT"}';
    const h: Record<string, string> = {};
    h['Content-Type'] = 'application/json';
    h['Accept'] = 'application/json';
    const res: HttpResult = await Http.postJson(XSTS_AUTH, body, h);
    if (!res.ok) {
      throw new Error(MsAuth.xstsError(res));
    }
    return JSON.parse(res.body) as XblJson;
  }

  /** XSTS 的失败原因藏在大写 XErr 字段里，这里翻译成可读文案 */
  private static xstsError(res: HttpResult): string {
    const raw: string = res.body;
    if (raw.indexOf('2148916233') >= 0) {
      return '该微软账户尚未创建 Xbox 档案，请先在 xbox.com 登录一次完成创建';
    }
    if (raw.indexOf('2148916235') >= 0) {
      return 'Xbox Live 在你所在的国家或地区不可用';
    }
    if (raw.indexOf('2148916238') >= 0) {
      return '该账户是未成年人账户，需由家庭组成人账户授权后才能用于游戏';
    }
    if (raw.indexOf('2148916236') >= 0 || raw.indexOf('2148916237') >= 0) {
      return '该账户需要完成 Xbox 成人验证';
    }
    return 'XSTS 授权失败：' + res.error;
  }

  private static async minecraftLogin(uhs: string, xstsToken: string): Promise<McLoginJson> {
    const body: string = '{"identityToken":"XBL3.0 x=' + uhs + ';' + xstsToken + '"}';
    const h: Record<string, string> = {};
    h['Content-Type'] = 'application/json';
    h['Accept'] = 'application/json';
    const res: HttpResult = await Http.postJson(MC_LOGIN, body, h);
    if (!res.ok) {
      throw new Error('获取 Minecraft 令牌失败：' + res.error);
    }
    return JSON.parse(res.body) as McLoginJson;
  }

  private static async profile(mcAccessToken: string): Promise<McProfileJson> {
    const h: Record<string, string> = {};
    h['Authorization'] = 'Bearer ' + mcAccessToken;
    h['Accept'] = 'application/json';
    const res: HttpResult = await Http.get(MC_PROFILE, h);
    if (!res.ok) {
      if (res.code === 404) {
        throw new Error('该微软账户未拥有 Minecraft: Java 版，或尚未创建玩家档案');
      }
      throw new Error('读取 Minecraft 档案失败：' + res.error);
    }
    return JSON.parse(res.body) as McProfileJson;
  }
}

/**
 * 第三方登录（authlib-injector / Yggdrasil 协议）。
 * 适用 LittleSkin、Blessing Skin 等自建皮肤站。
 */
export class YggAuth {
  static normalizeServer(input: string): string {
    let s: string = input.trim();
    if (s.length === 0) {
      throw new Error('请填写验证服务器地址');
    }
    if (s.indexOf('http://') !== 0 && s.indexOf('https://') !== 0) {
      s = 'https://' + s;
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /** 读取服务器元数据，用于确认地址有效并展示服务器名 */
  static async metadata(server: string): Promise<YggMetaJson> {
    const h: Record<string, string> = {};
    h['Accept'] = 'application/json';
    const res: HttpResult = await Http.get(server, h);
    if (!res.ok) {
      throw new Error('无法连接验证服务器：' + res.error);
    }
    return JSON.parse(res.body) as YggMetaJson;
  }

  static async authenticate(server: string, username: string, password: string): Promise<Account> {
    const root: string = YggAuth.normalizeServer(server);
    const clientToken: string = randomHex(32);
    const body: string = '{"username":"' + YggAuth.escape(username) + '","password":"' +
      YggAuth.escape(password) + '","clientToken":"' + clientToken + '","agent":{"name":"Minecraft","version":1}}';
    const h: Record<string, string> = {};
    h['Content-Type'] = 'application/json';
    h['Accept'] = 'application/json';
    const res: HttpResult = await Http.postJson(root + '/authserver/authenticate', body, h);
    if (!res.ok) {
      throw new Error('第三方登录失败，请检查账号密码：' + res.error);
    }
    const json: YggAuthenticateJson = JSON.parse(res.body) as YggAuthenticateJson;
    if (json.selectedProfile === undefined || json.selectedProfile === null) {
      throw new Error('该账户在此服务器上没有任何角色，请先在皮肤站创建角色');
    }
    const p: YggProfile = json.selectedProfile;
    const acc: Account = {
      id: 'ygg_' + randomHex(12),
      kind: ACC_THIRD,
      name: p.name,
      uuid: formatUuid(p.id),
      accessToken: json.accessToken,
      refreshToken: json.clientToken,
      server: root,
      expiresAt: Date.now() + 24 * 3600 * 1000,
      skinModel: 'steve',
      avatarSeed: p.name
    };
    return acc;
  }

  static async refresh(acc: Account): Promise<Account> {
    if (acc.server.length === 0) {
      throw new Error('第三方账户缺少服务器地址，请重新登录');
    }
    const body: string = '{"accessToken":"' + acc.accessToken + '","clientToken":"' +
      acc.refreshToken + '"}';
    const h: Record<string, string> = {};
    h['Content-Type'] = 'application/json';
    h['Accept'] = 'application/json';
    const res: HttpResult = await Http.postJson(acc.server + '/authserver/refresh', body, h);
    if (!res.ok) {
      throw new Error('第三方凭据续期失败，请重新登录：' + res.error);
    }
    const json: YggAuthenticateJson = JSON.parse(res.body) as YggAuthenticateJson;
    const out: Account = {
      id: acc.id,
      kind: acc.kind,
      name: json.selectedProfile !== undefined && json.selectedProfile !== null
        ? json.selectedProfile.name : acc.name,
      uuid: json.selectedProfile !== undefined && json.selectedProfile !== null
        ? formatUuid(json.selectedProfile.id) : acc.uuid,
      accessToken: json.accessToken,
      refreshToken: json.clientToken,
      server: acc.server,
      expiresAt: Date.now() + 24 * 3600 * 1000,
      skinModel: acc.skinModel,
      avatarSeed: acc.avatarSeed
    };
    return out;
  }

  /** JSON 字符串转义，账户密码里可能出现引号 */
  private static escape(s: string): string {
    let out: string = '';
    for (let i = 0; i < s.length; i++) {
      const c: string = s.charAt(i);
      if (c === '"' || c === '\\') {
        out += '\\' + c;
      } else if (c === '\n') {
        out += '\\n';
      } else if (c === '\r') {
        out += '\\r';
      } else if (c === '\t') {
        out += '\\t';
      } else {
        out += c;
      }
    }
    return out;
  }
}
