/**
 * Minecraft 官方 9 款默认皮肤。
 *
 * 数据来源与校验：
 * - 角色名单取自 Minecraft Wiki 的 Default skins 章节（Steve、Alex、Ari、Efe、Kai、Makena、Noor、Sunny、Zuri）
 * - 默认手臂模型：Ari、Kai、Steve、Sunny、Zuri 为经典（宽臂）；
 *   Alex、Efe、Makena、Noor 为纤细（细臂）
 * - 贴图已随应用打包在 rawfile/skins/，均为 64×64 PNG，
 *   不依赖网络，离线也能用
 *
 * 注意：美术资源版权归 Mojang Studios，此处仅用于让本地账户有可选的默认外观。
 */

export interface DefaultSkin {
  /** 资源文件名（不含路径与扩展名） */
  id: string;
  /** 展示名 */
  name: string;
  /** classic / slim */
  variant: string;
  /** rawfile 内路径 */
  file: string;
  /** 一句话描述 */
  note: string;
}

export class DefaultSkins {
  static list(): DefaultSkin[] {
    const list: DefaultSkin[] = [
      { id: 'steve', name: 'Steve', variant: 'classic', file: 'skins/steve.png', note: '经典 · 宽臂' },
      { id: 'alex', name: 'Alex', variant: 'slim', file: 'skins/alex.png', note: '纤细 · 细臂' },
      { id: 'ari', name: 'Ari', variant: 'classic', file: 'skins/ari.png', note: '经典 · 宽臂' },
      { id: 'efe', name: 'Efe', variant: 'slim', file: 'skins/efe.png', note: '纤细 · 细臂' },
      { id: 'kai', name: 'Kai', variant: 'classic', file: 'skins/kai.png', note: '经典 · 宽臂' },
      { id: 'makena', name: 'Makena', variant: 'slim', file: 'skins/makena.png', note: '纤细 · 细臂' },
      { id: 'noor', name: 'Noor', variant: 'slim', file: 'skins/noor.png', note: '纤细 · 细臂' },
      { id: 'sunny', name: 'Sunny', variant: 'classic', file: 'skins/sunny.png', note: '经典 · 宽臂' },
      { id: 'zuri', name: 'Zuri', variant: 'classic', file: 'skins/zuri.png', note: '经典 · 宽臂' }
    ];
    return list;
  }

  static byId(id: string): DefaultSkin | undefined {
    const list: DefaultSkin[] = DefaultSkins.list();
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === id) {
        return list[i];
      }
    }
    return undefined;
  }
}
