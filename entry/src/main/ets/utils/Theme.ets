/**
 * 主题与强调色。
 *
 * 为什么不用资源色：$r('app.color.*') 是编译期常量，运行时改不了。
 * 要做到「换主题色立即全局生效」，强调色必须运行时取值，
 * 因此 pcl_primary 系列改为读 AppStorage 的 K_ACCENT。
 *
 * 浅色/深色模式仍交给资源系统（resources/dark），
 * 强调色的淡色版本改用半透明实现，这样同一个值在明暗两种背景下都成立。
 */

export const K_ACCENT: string = 'pcl_accent';
export const K_COLOR_MODE: string = 'pcl_color_mode';

/** 预设强调色 */
export interface AccentPreset {
  key: string;
  name: string;
  color: string;
}

export class Theme {
  /**
   * 颜色模式：follow / light / dark
   * 与 ConfigurationConstant.ColorMode 的映射在 components/PersonalizePanel.ets 里做。
   */
  static presets(): AccentPreset[] {
    const list: AccentPreset[] = [
      { key: 'blue', name: 'EMCL 蓝', color: '#2F7FD1' },
      { key: 'green', name: '翡翠绿', color: '#16A34A' },
      { key: 'purple', name: '藤紫', color: '#8A5CD1' },
      { key: 'orange', name: '赤陶橙', color: '#E07B39' },
      { key: 'pink', name: '绯樱粉', color: '#D4517E' },
      { key: 'teal', name: '青碧', color: '#2E9E8F' }
    ];
    return list;
  }

  /** 默认主题：蓝色，贴近 PCL2 的视觉基调 */
  static defaultAccent(): string {
    return '#2F7FD1';
  }

  /** 当前强调色 */
  static accent(): string {
    const v: string | undefined = AppStorage.get<string>(K_ACCENT);
    if (v === undefined || v === null || v.length !== 7) {
      return Theme.defaultAccent();
    }
    return v;
  }

  /**
   * 强调色的淡色版：用 12% 不透明度叠加，
   * 既保持色相一致，又能在浅色与深色背景上都不刺眼。
   */
  static accentLight(): string {
    const a: string = Theme.accent();
    return '#1F' + a.substring(1);
  }

  /** 强调色的深色版，用于按压态 */
  static accentDark(): string {
    return Theme.shade(Theme.accent(), 0.82);
  }

  /** 强调色之上的文字色，所有预设都用白字 */
  static onAccent(): string {
    return '#FFFFFF';
  }

  /** 按 key 取预设色 */
  static accentOf(key: string): string {
    const list: AccentPreset[] = Theme.presets();
    for (let i = 0; i < list.length; i++) {
      if (list[i].key === key) {
        return list[i].color;
      }
    }
    return Theme.defaultAccent();
  }

  /** 当前 key（用于在个性化页高亮选中项） */
  static accentKey(): string {
    const cur: string = Theme.accent().toLowerCase();
    const list: AccentPreset[] = Theme.presets();
    for (let i = 0; i < list.length; i++) {
      if (list[i].color.toLowerCase() === cur) {
        return list[i].key;
      }
    }
    return 'blue';
  }

  /** 把 #RRGGBB 按比例调暗 */
  private static shade(hex: string, factor: number): string {
    if (hex.length !== 7) {
      return hex;
    }
    const r: number = parseInt(hex.substring(1, 3), 16);
    const g: number = parseInt(hex.substring(3, 5), 16);
    const b: number = parseInt(hex.substring(5, 7), 16);
    const nr: number = Math.max(0, Math.min(255, Math.round(r * factor)));
    const ng: number = Math.max(0, Math.min(255, Math.round(g * factor)));
    const nb: number = Math.max(0, Math.min(255, Math.round(b * factor)));
    return '#' + Theme.h2(nr) + Theme.h2(ng) + Theme.h2(nb);
  }

  private static h2(n: number): string {
    const s: string = n.toString(16);
    return s.length === 1 ? '0' + s : s;
  }
}
