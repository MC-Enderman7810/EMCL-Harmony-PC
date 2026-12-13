import { common } from '@kit.AbilityKit';
import { Account, Settings, NavPage, emptySettings } from '../model/Types';
import { Core, K_PAGE, K_ACCOUNTS, K_SETTINGS, K_SAFE_TOP, K_SAFE_BOTTOM, K_RUNTIME } from '../model/Core';
import { PclAvatar } from '../components/Widgets';
import { HomeView } from '../views/HomeView';
import { AccountView } from '../views/AccountView';
import { VersionView } from '../views/VersionView';
import { DownloadView } from '../views/DownloadView';
import { SettingsView } from '../views/SettingsView';
import { AboutView } from '../views/AboutView';
import { ResourceView } from '../views/ResourceView';
import { ServerView } from '../views/ServerView';
import { LogView } from '../views/LogView';
import { SkinView } from '../views/SkinView';
import { Theme, K_ACCENT } from '../utils/Theme';

interface NavItem {
  label: string;
  page: number;
  hint: string;
}

/**
 * 应用外壳：左侧竖向导航 + 顶部状态条 + 内容区。
 *
 * Pura 90 适配：
 * - 背景用 expandSafeArea 铺满到状态栏与导航条下方；
 * - 内容区按 safeTop / safeBottom 内缩，避开顶部居中挖孔与底部指示条；
 * - 导航栏宽 76vp，在 377vp 逻辑宽度下留出约 300vp 给内容。
 */
@Entry
@Component
struct Index {
  @StorageLink(K_PAGE) page: number = NavPage.HOME;
  @StorageLink(K_SAFE_TOP) safeTop: number = 0;
  @StorageLink(K_SAFE_BOTTOM) safeBottom: number = 0;
  @StorageLink(K_RUNTIME) runtimeReady: boolean = false;
  @StorageLink(K_ACCOUNTS) accounts: Account[] = [];
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();
  /** 订阅强调色，主题色改动后侧栏与顶栏即时刷新 */
  @StorageLink(K_ACCENT) accent: string = '#2F7FD1';
  /** 宽屏（鸿蒙电脑 / 平板横屏）使用展开式侧栏，手机保持窄栏。 */
  @State isWide: boolean = false;

  private navs: NavItem[] = [
    { label: '主页', page: NavPage.HOME, hint: '启动与概览' },
    { label: '账户', page: NavPage.ACCOUNT, hint: '登录方式' },
    { label: '皮肤', page: NavPage.SKIN, hint: '外观与模型' },
    { label: '服务器', page: NavPage.SERVER, hint: '推荐与状态' },
    { label: '版本', page: NavPage.VERSION, hint: '安装与下载' },
    { label: '资源', page: NavPage.RESOURCE, hint: '模组与光影' },
    { label: '下载', page: NavPage.DOWNLOAD, hint: '任务队列' },
    { label: '日志', page: NavPage.LOG, hint: '错误与复制' },
    { label: '设置', page: NavPage.SETTINGS, hint: '配色与目录' },
    { label: '关于', page: NavPage.ABOUT, hint: '鸣谢与说明' }
  ];

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    Core.init(ctx).catch((e: Error) => {
      Core.log('error', '初始化失败：' + e.message);
    });
  }

  private activeName(): string {
    for (let i = 0; i < this.accounts.length; i++) {
      if (this.accounts[i].id === this.settings.activeAccountId) {
        return this.accounts[i].name;
      }
    }
    return this.accounts.length > 0 ? this.accounts[0].name : '未登录';
  }

  private currentHint(): string {
    for (let i = 0; i < this.navs.length; i++) {
      if (this.navs[i].page === this.page) {
        return this.navs[i].hint;
      }
    }
    return '';
  }

  @Builder
  rail() {
    Column() {
      // 品牌块
      Column() {
        Text('EMCL')
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.onAccent())
      }
      .width(38)
      .height(38)
      .borderRadius(11)
      .backgroundColor(Theme.accent())
      .justifyContent(FlexAlign.Center)
      .margin({ top: 6, bottom: 10 })

      // 导航（10 项，项高 46vp）
      Column({ space: 3 }) {
        ForEach(this.navs, (item: NavItem) => {
          Column() {
            Text(this.isWide ? item.label : item.label.substring(0, 1))
              .fontSize(this.isWide ? 13 : 14)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.page === item.page
                ? Theme.accent() : $r('app.color.pcl_text_secondary'))
            if (!this.isWide) {
              Text(item.label)
                .fontSize(9)
                .fontColor(this.page === item.page
                  ? Theme.accent() : $r('app.color.pcl_text_hint'))
                .margin({ top: 1 })
            }
          }
          .width(this.isWide ? 168 : 54)
          .height(this.isWide ? 44 : 42)
          .borderRadius(11)
          .alignItems(this.isWide ? HorizontalAlign.Start : HorizontalAlign.Center)
          .padding(this.isWide ? { left: 16 } : { left: 0 })
          .justifyContent(FlexAlign.Center)
          .backgroundColor(this.page === item.page ? Theme.accentLight() : Color.Transparent)
          .onClick(() => {
            Core.put(K_PAGE, item.page);
          })
        }, (item: NavItem) => item.label)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)

      Blank()

      // 底部账户
      Column() {
        PclAvatar({ name: this.activeName(), avatarSize: 30 })
        Text(this.activeName())
          .fontSize(8)
          .fontColor($r('app.color.pcl_text_hint'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width(52)
          .textAlign(TextAlign.Center)
          .margin({ top: 4 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .onClick(() => {
        Core.put(K_PAGE, NavPage.ACCOUNT);
      })
    }
    .width(this.isWide ? 180 : 76)
    .height('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ top: this.safeTop + 4, bottom: 10 })
    .backgroundColor($r('app.color.pcl_rail'))
  }

  @Builder
  topBar() {
    Row({ space: 6 }) {
      Text(this.page === NavPage.HOME ? 'EMCL' : this.currentHint())
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.pcl_text_secondary'))
      Blank()
      Row({ space: 4 }) {
        Text('●')
          .fontSize(7)
          .fontColor(this.runtimeReady ? Theme.accent() : $r('app.color.pcl_warn'))
        Text(this.runtimeReady ? '运行时就绪' : '仅启动器模式')
          .fontSize(9)
          .fontColor($r('app.color.pcl_text_hint'))
      }
    }
    .width('100%')
    .height(36)
    .padding({ left: 16, right: 16 })
  }

  @Builder
  content() {
    if (this.page === NavPage.HOME) {
      HomeView()
    } else if (this.page === NavPage.ACCOUNT) {
      AccountView()
    } else if (this.page === NavPage.SKIN) {
      SkinView()
    } else if (this.page === NavPage.SERVER) {
      ServerView()
    } else if (this.page === NavPage.VERSION) {
      VersionView()
    } else if (this.page === NavPage.RESOURCE) {
      ResourceView()
    } else if (this.page === NavPage.DOWNLOAD) {
      DownloadView()
    } else if (this.page === NavPage.LOG) {
      LogView()
    } else if (this.page === NavPage.SETTINGS) {
      SettingsView()
    } else {
      AboutView()
    }
  }

  build() {
    Row() {
      this.rail()

      Column() {
        this.topBar()
        Column() {
          this.content()
        }
        .width('100%')
        .layoutWeight(1)
      }
      .layoutWeight(1)
      .height('100%')
      .padding({ bottom: this.safeBottom })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.pcl_bg'))
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const width: number = Number(newValue.width);
      const wide: boolean = width >= 900;
      if (wide !== this.isWide) {
        this.isWide = wide;
      }
    })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
