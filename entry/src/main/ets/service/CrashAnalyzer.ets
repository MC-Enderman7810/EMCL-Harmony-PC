/**
 * 崩溃日志分析。
 *
 * 主流启动器（PCL2 / HMCL）的招牌能力之一：把 java 的一坨堆栈
 * 翻译成「人话 + 该怎么做」。这里按已知崩溃签名做规则匹配，不求全，但求准。
 */

export interface CrashFinding {
  /** 一句话结论 */
  title: string;
  /** 命中的证据片段 */
  evidence: string;
  /** 建议动作 */
  advice: string;
  /** error / warn */
  level: string;
}

interface Rule {
  /** 命中任一关键字即算匹配 */
  keywords: string[];
  title: string;
  advice: string;
  level: string;
}

export class CrashAnalyzer {
  private static rules(): Rule[] {
    const list: Rule[] = [
      {
        keywords: ['java.lang.OutOfMemoryError', 'Java heap space', 'GC overhead limit exceeded'],
        title: '内存不足（OutOfMemoryError）',
        advice: '调大「设置 → 内存分配」里的最大内存；若已很大，检查是否装了过多模组或渲染距离过高。',
        level: 'error'
      },
      {
        keywords: ['UnsupportedClassVersionError', 'class file version', 'has been compiled by a more recent version'],
        title: 'Java 版本过低',
        advice: '这个版本需要更高版本的 Java（1.17+ 需 17，1.20.5+ 需 21）。在「设置 → Java 运行时」换成对应版本。',
        level: 'error'
      },
      {
        keywords: ['Could not find or load main class', 'NoClassDefFoundError', 'ClassNotFoundException'],
        title: '类路径不完整，缺少库',
        advice: '点版本页的「补全资源」并重新安装该版本，让 libraries 补齐；加载器版本还需「装 Fabric」补齐继承库。',
        level: 'error'
      },
      {
        keywords: ['Mixin apply failed', 'MixinTransformerError', 'mixin.injection'],
        title: '模组 Mixin 冲突',
        advice: '多个模组改动了同一处代码。逐个禁用模组二分排查，常见冲突源是优化类模组（Sodium/Optifine 等）。',
        level: 'error'
      },
      {
        keywords: ['Missing or unsupported mandatory dependencies', 'requires', 'incompatible mod set'],
        title: '缺少前置模组或版本不匹配',
        advice: '到「资源 → 模组」查看提示「缺少前置」的项，安装对应前置模组；并确认模组支持的 Minecraft 版本一致。',
        level: 'error'
      },
      {
        keywords: ['GLFW error', 'Failed to create window', 'Pixel format not accelerated', 'OpenGL'],
        title: '图形初始化失败',
        advice: '设备缺少可用的 OpenGL 支持。原生运行时需要图形桥接层，这类问题属于运行时移植范畴。',
        level: 'error'
      },
      {
        keywords: ['A fatal error has been detected by the Java Runtime Environment', 'SIGSEGV', 'EXCEPTION_ACCESS_VIOLATION'],
        title: 'JVM 层面崩溃（非游戏逻辑）',
        advice: '通常是 JNI/图形库不兼容。检查 JRE 是否与设备架构匹配，并查看同目录生成的 hs_err 日志。',
        level: 'error'
      },
      {
        keywords: ['java.lang.ClassCastException', 'java.lang.NullPointerException'],
        title: '模组代码异常',
        advice: '多为模组自身 bug 或模组间不兼容。定位堆栈里提到的模组名，更新或移除它。',
        level: 'warn'
      },
      {
        keywords: ['java.nio.file.AccessDeniedException', 'Permission denied', 'Read-only file system'],
        title: '文件权限问题',
        advice: '游戏目录不可写。检查「设置 → 游戏目录」是否指向可写位置。',
        level: 'error'
      },
      {
        keywords: ['Exception in thread "main"'],
        title: '主线程异常退出',
        advice: '看紧跟在后面的第一行 Caused by，通常能直接指出是哪个模组或哪个库。',
        level: 'warn'
      }
    ];
    return list;
  }

  /**
   * 分析文本，返回命中的结论。
   * 每类只报一次，避免同一个原因刷屏。
   */
  static analyze(text: string): CrashFinding[] {
    const out: CrashFinding[] = [];
    if (text === undefined || text === null || text.length === 0) {
      return out;
    }
    const rules: Rule[] = CrashAnalyzer.rules();
    for (let i = 0; i < rules.length; i++) {
      const rule: Rule = rules[i];
      let hit: string = '';
      for (let k = 0; k < rule.keywords.length; k++) {
        const kw: string = rule.keywords[k];
        const pos: number = text.indexOf(kw);
        if (pos >= 0) {
          hit = CrashAnalyzer.excerpt(text, pos);
          break;
        }
      }
      if (hit.length > 0) {
        const finding: CrashFinding = {
          title: rule.title,
          evidence: hit,
          advice: rule.advice,
          level: rule.level
        };
        out.push(finding);
      }
    }
    return out;
  }

  /** 取命中位置前后一小段，作为证据 */
  private static excerpt(text: string, pos: number): string {
    const start: number = pos > 80 ? pos - 80 : 0;
    const end: number = Math.min(text.length, pos + 160);
    let s: string = text.substring(start, end);
    s = s.replace(/\r/g, '');
    // 压成单行，避免撑爆界面
    s = s.replace(/\n/g, ' ⏎ ');
    return s.trim();
  }

  /** 是否看起来像有崩溃迹象 */
  static looksLikeCrash(text: string): boolean {
    if (text === undefined || text === null) {
      return false;
    }
    return text.indexOf('Exception') >= 0 || text.indexOf('Error') >= 0 ||
      text.indexOf('Caused by') >= 0 || text.indexOf('crash') >= 0;
  }
}
