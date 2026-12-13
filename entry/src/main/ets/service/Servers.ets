import { ServerEntry, ServerStatus, SrvJson } from '../model/ContentTypes';
import { Http, HttpResult } from './Http';

const STATUS_BASE: string = 'https://api.mcsrvstat.us/3/';

/**
 * 服务器推荐与状态查询。
 *
 * 推荐列表是内置的公开服务器（类型标注为社区常见分类），
 * 在线人数与版本号全部来自 mcsrvstat.us 的实时查询，
 * 不是写死的假数据——所以离线时会如实显示「离线」。
 */
export class Servers {
  /** 内置推荐列表 */
  static builtin(): ServerEntry[] {
    const list: ServerEntry[] = [
      { id: 'b_hypixel', name: 'Hypixel', address: 'mc.hypixel.net', note: '小游戏 · 全球最大', builtin: true },
      { id: 'b_wynncraft', name: 'Wynncraft', address: 'play.wynncraft.com', note: 'MMORPG · 内置任务线', builtin: true },
      { id: 'b_2b2t', name: '2b2t', address: '2b2t.org', note: '无政府 · 生存', builtin: true },
      { id: 'b_origin', name: 'Origin Realms', address: 'play.originrealms.com', note: '自定义世界 · 生存', builtin: true },
      { id: 'b_manacube', name: 'ManaCube', address: 'play.manacube.com', note: '多模式 · 小游戏', builtin: true },
      { id: 'b_cubecraft', name: 'CubeCraft', address: 'play.cubecraft.net', note: '小游戏 · 基岩互通', builtin: true },
      { id: 'b_purple', name: 'Purple Prison', address: 'purpleprison.org', note: '监狱服 · PvP', builtin: true },
      { id: 'b_gommeh', name: 'GommeHD', address: 'gommehd.net', note: 'PvP · 欧洲区', builtin: true }
    ];
    return list;
  }

  /**
   * 查询单个服务器状态。
   * 网络异常不抛错，而是返回带 error 的离线状态，让列表其余项照常刷新。
   */
  static async status(address: string): Promise<ServerStatus> {
    const clean: string = address.trim().replace(/ /g, '');
    if (clean.length === 0) {
      return Servers.failed(address, '地址为空');
    }
    let res: HttpResult;
    try {
      const h: Record<string, string> = {};
      h['Accept'] = 'application/json';
      res = await Http.get(STATUS_BASE + clean, h);
    } catch (e) {
      const err: Error = e as Error;
      return Servers.failed(address, err.message);
    }
    if (!res.ok) {
      return Servers.failed(address, res.error);
    }

    let json: SrvJson;
    try {
      json = JSON.parse(res.body) as SrvJson;
    } catch (e) {
      return Servers.failed(address, '状态数据解析失败');
    }

    const online: boolean = json.online === true;
    let players: number = 0;
    let maxPlayers: number = 0;
    if (json.players !== undefined && json.players !== null) {
      players = json.players.online !== undefined ? json.players.online : 0;
      maxPlayers = json.players.max !== undefined ? json.players.max : 0;
    }
    let motd: string = '';
    if (json.motd !== undefined && json.motd !== null &&
      json.motd.clean !== undefined && json.motd.clean !== null) {
      motd = json.motd.clean.join(' ').trim();
    }

    const st: ServerStatus = {
      address: address,
      checked: true,
      online: online,
      players: players,
      maxPlayers: maxPlayers,
      version: (json.version !== undefined && json.version !== null) ? json.version : '',
      motd: motd,
      error: online ? '' : '服务器当前离线'
    };
    return st;
  }

  private static failed(address: string, error: string): ServerStatus {
    const st: ServerStatus = {
      address: address,
      checked: true,
      online: false,
      players: 0,
      maxPlayers: 0,
      version: '',
      motd: '',
      error: error
    };
    return st;
  }
}
