import { webview } from '@kit.ArkWeb';
import { Account, Settings, emptySettings } from '../model/Types';
import { Core, K_ACCOUNTS, K_SETTINGS } from '../model/Core';
import { PclCard, PclButton, PclTag, PclAvatar, PclInput, PclEmpty } from '../components/Widgets';
import { MsAuth, DEFAULT_MS_CLIENT_ID } from '../service/Auth';
import { Toast } from '../utils/Toast';
import { Theme } from '../utils/Theme';

/**
 * 账户页。
 * 三种登录方式并列展示，微软登录用内置 WebView 走网页授权，
 * 拦截 oauth20_desktop.srf 回调即可拿到授权码。
 */
@Component
export struct AccountView {
  @StorageLink(K_ACCOUNTS) accounts: Account[] = [];
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();

  /** list | offline | third | ms */
  @State mode: string = 'list';
  @State offlineName: string = '';
  @State server: string = 'https://littleskin.cn/api/yggdrasil';
  @State username: string = '';
  @State password: string = '';
  @State busy: boolean = false;
  @State busyText: string = '';
  @State errorText: string = '';

  private webCtrl: webview.WebviewController = new webview.WebviewController();

  private clientId(): string {
    return this.settings.msClientId.length > 0 ? this.settings.msClientId : DEFAULT_MS_CLIENT_ID;
  }

  private kindLabel(kind: number): string {
    if (kind === 1) {
      return '微软账户';
    }
    if (kind === 2) {
      return '第三方账户';
    }
    return '离线账户';
  }

  private async doOffline(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.busyText = '正在生成离线 UUID…';
    this.errorText = '';
    try {
      await Core.loginOffline(this.offlineName);
      this.mode = 'list';
      this.offlineName = '';
      Toast.show(this.getUIContext(), '离线账户已添加');
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
    } finally {
      this.busy = false;
    }
  }

  private async doThird(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (this.username.length === 0 || this.password.length === 0) {
      this.errorText = '请填写邮箱与密码';
      return;
    }
    this.busy = true;
    this.busyText = '正在向验证服务器认证…';
    this.errorText = '';
    try {
      await Core.loginThirdParty(this.server, this.username, this.password);
      this.mode = 'list';
      this.username = '';
      this.password = '';
      Toast.show(this.getUIContext(), '第三方账户已添加');
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
    } finally {
      this.busy = false;
    }
  }

  private async finishMs(code: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.busyText = '正在完成 Xbox 与 Minecraft 认证…';
    this.errorText = '';
    try {
      await Core.loginMicrosoft(code);
      this.mode = 'list';
      Toast.show(this.getUIContext(), '微软账户登录成功');
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
      this.mode = 'list';
    } finally {
      this.busy = false;
    }
  }

  private async refresh(acc: Account): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.busyText = '正在刷新凭据…';
    try {
      await Core.refreshAccount(acc);
      Toast.show(this.getUIContext(), '凭据已刷新');
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
    } finally {
      this.busy = false;
    }
  }

  private confirmRemove(acc: Account): void {
    this.getUIContext().showAlertDialog({
      title: '移除账户',
      message: '确定要移除「' + acc.name + '」吗？',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '移除',
        fontColor: '#D64545',
        action: () => {
          Core.removeAccount(acc.id);
        }
      }
    });
  }

  @Builder
  methodCard(title: string, desc: string, action: string, target: string) {
    Column() {
      Row() {
        Text(title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.pcl_text_primary'))
        Blank()
        Text(action)
          .fontSize(11)
          .fontColor(Theme.accent())
      }
      .width('100%')

      Text(desc)
        .fontSize(10)
        .lineHeight(15)
        .fontColor($r('app.color.pcl_text_hint'))
        .width('100%')
        .margin({ top: 5 })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .backgroundColor($r('app.color.pcl_card'))
    .borderRadius(12)
    .onClick(() => {
      this.errorText = '';
      this.mode = target;
    })
  }

  @Builder
  header(title: string) {
    Row() {
      Text('‹ 返回')
        .fontSize(13)
        .fontColor(Theme.accent())
        .onClick(() => {
          this.mode = 'list';
          this.errorText = '';
          this.busy = false;
        })
      Blank()
      Text(title)
        .fontSize(13)
        .fontColor($r('app.color.pcl_text_secondary'))
    }
    .width('100%')
    .padding({ bottom: 10 })
  }

  @Builder
  errorBox() {
    if (this.errorText.length > 0) {
      Text(this.errorText)
        .fontSize(11)
        .lineHeight(17)
        .fontColor($r('app.color.pcl_error'))
        .width('100%')
        .padding(10)
        .backgroundColor('#FDECEC')
        .borderRadius(8)
        .margin({ bottom: 10 })
    }
  }

  @Builder
  busyBox() {
    if (this.busy) {
      Row({ space: 8 }) {
        LoadingProgress()
          .width(18)
          .height(18)
          .color(Theme.accent())
        Text(this.busyText)
          .fontSize(11)
          .fontColor($r('app.color.pcl_text_secondary'))
      }
      .width('100%')
      .padding(10)
      .backgroundColor($r('app.color.pcl_input'))
      .borderRadius(8)
      .margin({ bottom: 10 })
    }
  }

  // ---------------- 微软登录 ----------------
  @Builder
  msPanel() {
    Column() {
      this.header('微软账户登录')
      if (this.busy) {
        this.busyBox()
      }
      Web({ src: MsAuth.authorizeUrl(this.clientId()), controller: this.webCtrl })
        .width('100%')
        .layoutWeight(1)
        .borderRadius(12)
        .backgroundColor(Color.White)
        .domStorageAccess(true)
        .javaScriptAccess(true)
        .multiWindowAccess(false)
        .onLoadIntercept((event: OnLoadInterceptEvent) => {
          const url: string = event.data.getRequestUrl();
          if (url.indexOf('oauth20_desktop.srf') >= 0 || url.indexOf('code=') >= 0) {
            const code: string = MsAuth.extractCode(url);
            if (code.length > 0) {
              this.finishMs(code);
            }
            return true;
          }
          return false;
        })
        .onPageEnd(() => {
          // 双保险：某些跳转不触发拦截时，从当前 URL 再抓一次
          try {
            const cur: string = this.webCtrl.getUrl();
            if (cur.indexOf('code=') >= 0) {
              const code: string = MsAuth.extractCode(cur);
              if (code.length > 0) {
                this.finishMs(code);
              }
            }
          } catch (e) {
            // 忽略：页面尚未就绪
          }
        })

      Row({ space: 8 }) {
        Button('重新加载登录页')
          .type(ButtonType.Normal)
          .height(32)
          .borderRadius(8)
          .fontSize(11)
          .backgroundColor(Theme.accentLight())
          .fontColor(Theme.accent())
          .onClick(() => {
            this.webCtrl.refresh();
          })
        Text('页面空白时先重试，仍失败请检查模拟器网络。')
          .fontSize(10)
          .fontColor($r('app.color.pcl_text_hint'))
          .layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 8 })

      Text('登录页由微软官方提供，账号密码不经过本应用。')
        .fontSize(10)
        .lineHeight(15)
        .fontColor($r('app.color.pcl_text_hint'))
        .width('100%')
        .margin({ top: 6 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 4, bottom: 16 })
  }

  // ---------------- 离线登录 ----------------
  @Builder
  offlinePanel() {
    Scroll() {
      Column() {
        this.header('离线登录')
        this.errorBox()

        PclCard() {
          Column({ space: 10 }) {
            Text('玩家名')
              .fontSize(12)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
            PclInput({
              placeholder: '输入 1-16 个字符',
              text: this.offlineName,
              onTextChange: (v: string) => {
                this.offlineName = v;
              }
            })
            Text('离线账户的 UUID 由「OfflinePlayer:玩家名」的 MD5 计算得出，与 Java 端算法完全一致，' +
              '同一个名字在任何设备上都会得到相同 UUID。')
              .fontSize(10)
              .lineHeight(16)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
            PclButton({
              label: this.busy ? '处理中…' : '添加离线账户',
              kind: 'primary',
              disabled: this.busy,
              onTap: () => {
                this.doOffline();
              }
            })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 16 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  // ---------------- 第三方登录 ----------------
  @Builder
  thirdPanel() {
    Scroll() {
      Column() {
        this.header('第三方登录')
        this.errorBox()

        PclCard() {
          Column({ space: 10 }) {
            Text('验证服务器')
              .fontSize(12)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
            PclInput({
              placeholder: 'https://littleskin.cn/api/yggdrasil',
              text: this.server,
              onTextChange: (v: string) => {
                this.server = v;
              }
            })

            Row({ space: 6 }) {
              Text('LittleSkin')
                .fontSize(10)
                .fontColor(Theme.accent())
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .backgroundColor(Theme.accentLight())
                .borderRadius(6)
                .onClick(() => {
                  this.server = 'https://littleskin.cn/api/yggdrasil';
                })
              Text('自定义地址')
                .fontSize(10)
                .fontColor($r('app.color.pcl_text_hint'))
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .backgroundColor($r('app.color.pcl_input'))
                .borderRadius(6)
                .onClick(() => {
                  this.server = 'https://';
                })
            }
            .width('100%')

            Text('邮箱 / 用户名')
              .fontSize(12)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
            PclInput({
              placeholder: '皮肤站账号',
              text: this.username,
              onTextChange: (v: string) => {
                this.username = v;
              }
            })

            Text('密码')
              .fontSize(12)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
            PclInput({
              placeholder: '皮肤站密码',
              text: this.password,
              isPassword: true,
              onTextChange: (v: string) => {
                this.password = v;
              }
            })

            Text('遵循 authlib-injector / Yggdrasil 协议，支持 LittleSkin、Blessing Skin 等自建皮肤站。' +
              '登录成功后启动参数会自动附加 -javaagent:authlib-injector.jar。')
              .fontSize(10)
              .lineHeight(16)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')

            PclButton({
              label: this.busy ? '认证中…' : '登录',
              kind: 'primary',
              disabled: this.busy,
              onTap: () => {
                this.doThird();
              }
            })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 16 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  // ---------------- 账户列表 ----------------
  @Builder
  listPanel() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Text('账户')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.pcl_text_primary'))
          Blank()
          Text('' + this.accounts.length + ' 个')
            .fontSize(11)
            .fontColor($r('app.color.pcl_text_hint'))
        }
        .width('100%')

        this.errorBox()

        // 登录方式
        Row({ space: 8 }) {
          this.methodCard('微软账户', 'Xbox 认证链', '登录 ›', 'ms')
          this.methodCard('第三方', 'authlib-injector', '登录 ›', 'third')
          this.methodCard('离线', '本地 UUID', '添加 ›', 'offline')
        }
        .width('100%')

        // 已登录账户
        if (this.accounts.length === 0) {
          PclCard() {
            PclEmpty({ text: '还没有账户\n先选择上面任一方式登录' })
          }
        } else {
          ForEach(this.accounts, (acc: Account) => {
            PclCard() {
              Column() {
                Row({ space: 10 }) {
                  PclAvatar({ name: acc.name, avatarSize: 38 })
                  Column() {
                    Row({ space: 6 }) {
                      Text(acc.name)
                        .fontSize(14)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.pcl_text_primary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (acc.id === this.settings.activeAccountId) {
                        PclTag({ text: '当前', tone: 'primary' })
                      }
                    }
                    Text(this.kindLabel(acc.kind) + ' · ' + acc.uuid.substring(0, 8))
                      .fontSize(10)
                      .fontColor($r('app.color.pcl_text_hint'))
                      .margin({ top: 2 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')

                Row({ space: 8 }) {
                  Button('设为当前')
                    .type(ButtonType.Normal)
                    .height(32)
                    .borderRadius(8)
                    .fontSize(11)
                    .backgroundColor(acc.id === this.settings.activeAccountId
                      ? Theme.accentLight() : $r('app.color.pcl_input'))
                    .fontColor(acc.id === this.settings.activeAccountId
                      ? Theme.accent() : $r('app.color.pcl_text_secondary'))
                    .padding({ left: 12, right: 12 })
                    .onClick(() => {
                      Core.selectAccount(acc.id);
                    })

                  if (acc.kind !== 0) {
                    Button('刷新凭据')
                      .type(ButtonType.Normal)
                      .height(32)
                      .borderRadius(8)
                      .fontSize(11)
                      .backgroundColor($r('app.color.pcl_input'))
                      .fontColor($r('app.color.pcl_text_secondary'))
                      .padding({ left: 12, right: 12 })
                      .onClick(() => {
                        this.refresh(acc);
                      })
                  }

                  Blank()

                  Button('移除')
                    .type(ButtonType.Normal)
                    .height(32)
                    .borderRadius(8)
                    .fontSize(11)
                    .backgroundColor('#FDECEC')
                    .fontColor($r('app.color.pcl_error'))
                    .padding({ left: 12, right: 12 })
                    .onClick(() => {
                      this.confirmRemove(acc);
                    })
                }
                .width('100%')
                .margin({ top: 10 })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }, (acc: Account) => acc.id)
        }

        if (this.busy) {
          this.busyBox()
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  build() {
    Column() {
      if (this.mode === 'ms') {
        this.msPanel()
      } else if (this.mode === 'offline') {
        this.offlinePanel()
      } else if (this.mode === 'third') {
        this.thirdPanel()
      } else {
        this.listPanel()
      }
    }
    .width('100%')
    .height('100%')
  }
}
