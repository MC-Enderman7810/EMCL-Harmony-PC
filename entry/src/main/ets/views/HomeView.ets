import { Settings, InstalledVersion, NewsItem, Account, LogLine, emptySettings, NavPage } from '../model/Types';
import {
  Core, K_SETTINGS, K_ACCOUNTS, K_INSTALLED, K_NEWS, K_RUNTIME, K_RUNTIME_NOTE, K_PAGE, K_LOGS
} from '../model/Core';
import { PclCard, PclButton, PclTag, PclAvatar } from '../components/Widgets';
import { Clipboard } from '../utils/Clipboard';
import { Toast } from '../utils/Toast';
import { Theme } from '../utils/Theme';
import { HolidayInfo, currentHoliday, presetImage } from '../model/Holiday';

/**
 * 主页。
 * 布局顺序刻意贴近 PCL2：上方启动区 -> 状态速览 -> 快捷入口 -> 公告。
 */
@Component
export struct HomeView {
  @StorageLink(K_ACCOUNTS) accounts: Account[] = [];
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();
  @StorageLink(K_INSTALLED) installed: InstalledVersion[] = [];
  @StorageLink(K_NEWS) news: NewsItem[] = [];
  @StorageLink(K_RUNTIME) runtimeReady: boolean = false;
  @StorageLink(K_RUNTIME_NOTE) runtimeNote: string = '';
  @State launching: boolean = false;
  @State resultText: string = '';
  @State resultOk: boolean = false;
  /** 鸿蒙电脑/平板横屏：快捷入口改为四列，内容宽度限制在阅读区间。 */
  @State isWide: boolean = false;

  private activeName(): string {
    for (let i = 0; i < this.accounts.length; i++) {
      if (this.accounts[i].id === this.settings.activeAccountId) {
        return this.accounts[i].name;
      }
    }
    return this.accounts.length > 0 ? this.accounts[0].name : '未登录';
  }

  private activeKind(): string {
    for (let i = 0; i < this.accounts.length; i++) {
      if (this.accounts[i].id === this.settings.activeAccountId) {
        return HomeView.kindLabel(this.accounts[i].kind);
      }
    }
    return this.accounts.length > 0 ? HomeView.kindLabel(this.accounts[0].kind) : '点击右侧登录';
  }

  private static kindLabel(kind: number): string {
    if (kind === 1) {
      return '微软账户';
    }
    if (kind === 2) {
      return '第三方账户';
    }
    return '离线账户';
  }

  private versionIndex(): number {
    for (let i = 0; i < this.installed.length; i++) {
      if (this.installed[i].id === this.settings.activeVersionId) {
        return i;
      }
    }
    return 0;
  }

  private versionLabel(): string {
    if (this.installed.length === 0) {
      return '未安装';
    }
    return this.installed[this.versionIndex()].id;
  }

  private selectOptions(): SelectOption[] {
    const out: SelectOption[] = [];
    for (let i = 0; i < this.installed.length; i++) {
      const opt: SelectOption = { value: this.installed[i].id };
      out.push(opt);
    }
    return out;
  }

  private async doLaunch(): Promise<void> {
    if (this.launching) {
      return;
    }
    this.launching = true;
    this.resultText = '';
    try {
      const msg: string = await Core.launch();
      if (msg.length === 0) {
        this.resultOk = true;
        this.resultText = '启动指令已发送。';
      } else {
        this.resultOk = false;
        this.resultText = msg;
      }
    } catch (e) {
      const err: Error = e as Error;
      this.resultOk = false;
      this.resultText = err.message;
    } finally {
      this.launching = false;
    }
  }

  private async copyCommand(): Promise<void> {
    const cmd: string = Core.buildLaunchCommand();
    if (cmd.length === 0) {
      Toast.show(this.getUIContext(), '请先添加账户并安装版本');
      return;
    }
    const ok: boolean = await Clipboard.copy(cmd);
    Toast.show(this.getUIContext(), ok ? '启动命令已复制到剪贴板' : '复制失败');
  }

  /**
   * 复制完整的错误现场：版本与账户、启动结果、最近 40 条日志。
   * 单条报错往往看不出原因，带上上下文才有排查价值。
   */
  private async copyErrorInfo(): Promise<void> {
    const parts: string[] = [];
    parts.push('===== EMCL 错误信息 =====');
    parts.push('版本：' + this.versionLabel() + '  账户：' + this.activeName());
    const d: Date = new Date();
    parts.push('时间：' + d.getFullYear() + '-' + (d.getMonth() + 1) + '-' + d.getDate() +
      ' ' + d.getHours() + ':' + d.getMinutes());
    parts.push('');
    if (this.resultText.length > 0) {
      parts.push('--- 启动结果 ---');
      parts.push(this.resultText);
      parts.push('');
    }
    const logs: LogLine[] | undefined = AppStorage.get<LogLine[]>(K_LOGS);
    if (logs !== undefined && logs.length > 0) {
      parts.push('--- 近期日志 ---');
      const start: number = logs.length > 40 ? logs.length - 40 : 0;
      for (let i = start; i < logs.length; i++) {
        parts.push('[' + logs[i].time + '] [' + logs[i].level + '] ' + logs[i].text);
      }
    }
    const ok: boolean = await Clipboard.copy(parts.join('\n'));
    Toast.show(this.getUIContext(), ok ? '错误信息已复制' : '复制失败');
  }

  private goto(page: number): void {
    Core.put(K_PAGE, page);
  }


  private homeRawfile(): string {
    const h: HolidayInfo | undefined = currentHoliday(new Date());
    return presetImage(this.settings.holidayPreset, h);
  }
  @Builder
  statCard(value: string, label: string) {
    Column() {
      Text(value)
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.pcl_text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(label)
        .fontSize(10)
        .fontColor($r('app.color.pcl_text_secondary'))
        .margin({ top: 2 })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .padding({ top: 12, bottom: 12 })
    .backgroundColor($r('app.color.pcl_card'))
    .borderRadius(12)
  }

  @Builder
  quickEntry(title: string, desc: string, page: number) {
    Column() {
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.pcl_text_primary'))
      Text(desc)
        .fontSize(10)
        .fontColor($r('app.color.pcl_text_hint'))
        .margin({ top: 3 })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .backgroundColor($r('app.color.pcl_card'))
    .borderRadius(12)
    .onClick(() => {
      this.goto(page);
    })
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.settings.customBackground.length > 0) {
          Image('file://' + this.settings.customBackground)
            .width('100%')
            .height(150)
            .objectFit(ImageFit.Cover)
            .borderRadius(16)
        } else if (this.homeRawfile().length > 0) {
          Image($rawfile(this.homeRawfile()))
            .width('100%')
            .height(150)
            .objectFit(ImageFit.Cover)
            .borderRadius(16)
        }

        // ---------- 启动区 ----------
        Column() {
          Row() {
            Column() {
              Text('Minecraft')
                .fontSize(23)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.pcl_text_primary'))
              Text('Java Edition')
                .fontSize(11)
                .fontColor($r('app.color.pcl_text_hint'))
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)

            Blank()

            Row({ space: 6 }) {
              PclAvatar({ name: this.activeName(), avatarSize: 28 })
              Column() {
                Text(this.activeName())
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.pcl_text_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(this.activeKind())
                  .fontSize(9)
                  .fontColor($r('app.color.pcl_text_hint'))
              }
              .alignItems(HorizontalAlign.End)
            }
            .constraintSize({ maxWidth: 150 })
            .onClick(() => {
              this.goto(NavPage.ACCOUNT);
            })
          }
          .width('100%')

          Divider()
            .color($r('app.color.pcl_divider'))
            .margin({ top: 12, bottom: 10 })

          Row() {
            Text('游戏版本')
              .fontSize(12)
              .fontColor($r('app.color.pcl_text_secondary'))
            Blank()
            if (this.installed.length > 0) {
              Select(this.selectOptions())
                .selected(this.versionIndex())
                .value(this.versionLabel())
                .font({ size: 13 })
                .fontColor($r('app.color.pcl_text_primary'))
                .selectedOptionBgColor(Theme.accentLight())
                .selectedOptionFontColor(Theme.accent())
                .optionBgColor($r('app.color.pcl_card'))
                .optionFontColor($r('app.color.pcl_text_primary'))
                .width(150)
                .onSelect((index: number) => {
                  Core.selectVersion(this.installed[index].id);
                })
            } else {
              Row({ space: 4 }) {
                Text('未安装')
                  .fontSize(12)
                  .fontColor($r('app.color.pcl_warn'))
                Text('去获取 ›')
                  .fontSize(12)
                  .fontColor(Theme.accent())
              }
              .onClick(() => {
                this.goto(NavPage.VERSION);
              })
            }
          }
          .width('100%')

          PclButton({
            label: this.launching ? '正在装配启动参数…' : '启动游戏',
            kind: 'primary',
            btnHeight: 54,
            onTap: () => {
              this.doLaunch();
            }
          })
            .margin({ top: 12 })

          Row({ space: 5 }) {
            Text('●')
              .fontSize(8)
              .fontColor(this.runtimeReady ? Theme.accent() : $r('app.color.pcl_warn'))
            Text(this.runtimeReady ? '运行时已就绪' : '本机无 Java 运行时，启动会给出诊断信息')
              .fontSize(10)
              .fontColor($r('app.color.pcl_text_hint'))
          }
          .width('100%')
          .margin({ top: 8 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(16)
        .backgroundColor($r('app.color.pcl_card'))
        .borderRadius(16)

        // ---------- 启动结果 ----------
        if (this.resultText.length > 0) {
          PclCard() {
            Column({ space: 8 }) {
              Row() {
                PclTag({
                  text: this.resultOk ? '已发送' : '需要处理',
                  tone: this.resultOk ? 'primary' : 'warn'
                })
                Blank()
                Text('收起')
                  .fontSize(11)
                  .fontColor($r('app.color.pcl_text_secondary'))
                  .onClick(() => {
                    this.resultText = '';
                  })
              }
              .width('100%')

              Text(this.resultText)
                .fontSize(12)
                .lineHeight(19)
                .fontColor($r('app.color.pcl_text_secondary'))
                .width('100%')

              // 用 Flex 自动换行，按钮多时自动落到下一行，避免在窄屏溢出
              Flex({ wrap: FlexWrap.Wrap }) {
                Button('复制启动命令')
                  .type(ButtonType.Normal)
                  .height(36)
                  .borderRadius(9)
                  .fontSize(12)
                  .backgroundColor(Theme.accentLight())
                  .fontColor(Theme.accent())
                  .padding({ left: 14, right: 14 })
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => {
                    this.copyCommand();
                  })
                if (!this.resultOk) {
                  Button('配置运行时')
                    .type(ButtonType.Normal)
                    .height(36)
                    .borderRadius(9)
                    .fontSize(12)
                    .backgroundColor(Theme.accent())
                    .fontColor(Theme.onAccent())
                    .padding({ left: 14, right: 14 })
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.goto(NavPage.SETTINGS);
                    })
                  Button('复制错误信息')
                    .type(ButtonType.Normal)
                    .height(36)
                    .borderRadius(9)
                    .fontSize(12)
                    .backgroundColor($r('app.color.pcl_input'))
                    .fontColor($r('app.color.pcl_text_primary'))
                    .padding({ left: 14, right: 14 })
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.copyErrorInfo();
                    })
                }
              }
              .width('100%')
              .margin({ bottom: -8 })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
        }

        // ---------- 状态速览 ----------
        Row({ space: 8 }) {
          this.statCard(this.runtimeReady ? '可用' : '缺失', 'Java 运行时')
          this.statCard('' + this.installed.length, '已安装版本')
          this.statCard(this.settings.maxMemoryMb + 'M', '内存上限')
        }
        .width('100%')

        // ---------- 快捷入口 ----------
        if (this.isWide) {
          Row({ space: 8 }) {
            this.quickEntry('版本管理', this.installed.length > 0 ? this.versionLabel() : '下载游戏版本', NavPage.VERSION)
            this.quickEntry('账户管理', this.activeName(), NavPage.ACCOUNT)
            this.quickEntry('资源管理', '模组 · 光影', NavPage.RESOURCE)
            this.quickEntry('服务器', '推荐 · 实时状态', NavPage.SERVER)
          }
          .width('100%')
        } else {
          Row({ space: 8 }) {
            this.quickEntry('版本管理', this.installed.length > 0 ? this.versionLabel() : '下载游戏版本', NavPage.VERSION)
            this.quickEntry('账户管理', this.activeName(), NavPage.ACCOUNT)
          }
          .width('100%')

          Row({ space: 8 }) {
            this.quickEntry('资源管理', '模组 · 光影', NavPage.RESOURCE)
            this.quickEntry('服务器', '推荐 · 实时状态', NavPage.SERVER)
          }
          .width('100%')
        }

        // ---------- 公告 ----------
        PclCard() {
          Column() {
            Row() {
              Text('启动器公告')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.pcl_text_primary'))
              Blank()
              Text('' + this.news.length + ' 条')
                .fontSize(10)
                .fontColor($r('app.color.pcl_text_hint'))
            }
            .width('100%')
            .margin({ bottom: 6 })

            ForEach(this.news, (item: NewsItem, index: number) => {
              Column() {
                Row({ space: 6 }) {
                  PclTag({
                    text: item.tag,
                    tone: item.tag === '限制' ? 'warn' : (item.tag === '功能' ? 'primary' : 'muted')
                  })
                  Text(item.time)
                    .fontSize(10)
                    .fontColor($r('app.color.pcl_text_hint'))
                  Blank()
                }
                .width('100%')

                Text(item.title)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.pcl_text_primary'))
                  .width('100%')
                  .margin({ top: 5 })

                Text(item.body)
                  .fontSize(11)
                  .lineHeight(17)
                  .fontColor($r('app.color.pcl_text_secondary'))
                  .width('100%')
                  .margin({ top: 3 })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding({ top: index === 0 ? 2 : 10, bottom: 10 })
              .border(index === 0
                ? { width: 0 }
                : { width: { top: 1 }, color: $r('app.color.pcl_divider') })
            }, (item: NewsItem) => item.title)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 1180 })
      .padding({
        left: this.isWide ? 28 : 16,
        right: this.isWide ? 28 : 16,
        top: 4,
        bottom: 24
      })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const wide: boolean = Number(newValue.width) >= 900;
      if (wide !== this.isWide) {
        this.isWide = wide;
      }
    })
  }
}
