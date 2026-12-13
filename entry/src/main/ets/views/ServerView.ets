import { Settings, emptySettings } from '../model/Types';
import { ServerEntry, ServerStatus } from '../model/ContentTypes';
import { K_SETTINGS } from '../model/Core';
import { PclCard, PclTag, PclEmpty, PclInput } from '../components/Widgets';
import { Servers } from '../service/Servers';
import { Store } from '../service/Store';
import { Clipboard } from '../utils/Clipboard';
import { Toast } from '../utils/Toast';
import { Theme } from '../utils/Theme';

/**
 * 服务器页。
 *
 * 推荐列表内置，在线人数 / 版本 / MOTD 全部来自 mcsrvstat.us 实时查询；
 * 查询是串行的并且带间隔，避免把免费接口打爆（官方对频率有限制）。
 */
@Component
export struct ServerView {
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();

  @State custom: ServerEntry[] = [];
  @State statuses: ServerStatus[] = [];
  @State checking: string = '';
  @State progressText: string = '';
  @State newName: string = '';
  @State newAddr: string = '';

  aboutToAppear(): void {
    this.loadCustom();
  }

  private async loadCustom(): Promise<void> {
    this.custom = await Store.loadServers();
  }

  private allServers(): ServerEntry[] {
    const builtin: ServerEntry[] = Servers.builtin();
    const out: ServerEntry[] = [];
    for (let i = 0; i < builtin.length; i++) {
      out.push(builtin[i]);
    }
    for (let i = 0; i < this.custom.length; i++) {
      out.push(this.custom[i]);
    }
    return out;
  }

  private statusOf(address: string): ServerStatus | undefined {
    for (let i = 0; i < this.statuses.length; i++) {
      if (this.statuses[i].address === address) {
        return this.statuses[i];
      }
    }
    return undefined;
  }

  private putStatus(st: ServerStatus): void {
    const list: ServerStatus[] = this.statuses.slice();
    let found: boolean = false;
    for (let i = 0; i < list.length; i++) {
      if (list[i].address === st.address) {
        list[i] = st;
        found = true;
        break;
      }
    }
    if (!found) {
      list.push(st);
    }
    this.statuses = list;
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }

  private async checkAll(): Promise<void> {
    if (this.checking.length > 0) {
      return;
    }
    this.checking = 'all';
    const list: ServerEntry[] = this.allServers();
    for (let i = 0; i < list.length; i++) {
      this.progressText = '正在查询 ' + (i + 1) + '/' + list.length + ' · ' + list[i].name;
      const st: ServerStatus = await Servers.status(list[i].address);
      this.putStatus(st);
      if (i < list.length - 1) {
        await this.sleep(1100);
      }
    }
    this.progressText = '';
    this.checking = '';
    Toast.show(this.getUIContext(), '状态已更新');
  }

  private async checkOne(entry: ServerEntry): Promise<void> {
    if (this.checking.length > 0) {
      return;
    }
    this.checking = entry.address;
    this.progressText = '正在查询 ' + entry.name;
    const st: ServerStatus = await Servers.status(entry.address);
    this.putStatus(st);
    this.progressText = '';
    this.checking = '';
  }

  private async copyAddress(address: string): Promise<void> {
    const ok: boolean = await Clipboard.copy(address);
    Toast.show(this.getUIContext(), ok ? '地址已复制：' + address : '复制失败');
  }

  private async addCustom(): Promise<void> {
    const name: string = this.newName.trim();
    const addr: string = this.newAddr.trim();
    if (addr.length === 0) {
      Toast.show(this.getUIContext(), '请填写服务器地址');
      return;
    }
    const list: ServerEntry[] = this.allServers();
    for (let i = 0; i < list.length; i++) {
      if (list[i].address.toLowerCase() === addr.toLowerCase()) {
        Toast.show(this.getUIContext(), '该服务器已在列表中');
        return;
      }
    }
    const entry: ServerEntry = {
      id: 'c_' + Date.now(),
      name: name.length > 0 ? name : addr,
      address: addr,
      note: '自定义',
      builtin: false
    };
    const next: ServerEntry[] = this.custom.slice();
    next.push(entry);
    this.custom = next;
    await Store.saveServers(next);
    this.newName = '';
    this.newAddr = '';
    Toast.show(this.getUIContext(), '已添加');
  }

  private async removeCustom(entry: ServerEntry): Promise<void> {
    const next: ServerEntry[] = this.custom.filter((s: ServerEntry) => s.id !== entry.id);
    this.custom = next;
    await Store.saveServers(next);
    const kept: ServerStatus[] = this.statuses.filter((s: ServerStatus) => s.address !== entry.address);
    this.statuses = kept;
    Toast.show(this.getUIContext(), '已移除');
  }

  @Builder
  statusLine(address: string) {
    Column() {
      if (this.statusOf(address) === undefined) {
        Text('尚未查询状态')
          .fontSize(10)
          .fontColor($r('app.color.pcl_text_hint'))
          .width('100%')
      } else {
        Row({ space: 6 }) {
          Text('●')
            .fontSize(7)
            .fontColor(this.statusOf(address)!.online ? Theme.accent() : $r('app.color.pcl_error'))
          Text(this.statusOf(address)!.online
            ? this.statusOf(address)!.players + ' / ' + this.statusOf(address)!.maxPlayers + ' 在线'
            : '离线')
            .fontSize(10)
            .fontColor(this.statusOf(address)!.online
              ? $r('app.color.pcl_text_secondary') : $r('app.color.pcl_error'))
          if (this.statusOf(address)!.version.length > 0) {
            PclTag({ text: this.statusOf(address)!.version, tone: 'muted' })
          }
          Blank()
        }
        .width('100%')

        if (this.statusOf(address)!.motd.length > 0) {
          Text(this.statusOf(address)!.motd)
            .fontSize(9)
            .fontColor($r('app.color.pcl_text_hint'))
            .width('100%')
            .margin({ top: 3 })
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        } else if (this.statusOf(address)!.error.length > 0) {
          Text(this.statusOf(address)!.error)
            .fontSize(9)
            .fontColor($r('app.color.pcl_text_hint'))
            .width('100%')
            .margin({ top: 3 })
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Text('服务器')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.pcl_text_primary'))
          Blank()
          Button(this.checking === 'all' ? '查询中…' : '刷新全部')
            .type(ButtonType.Normal)
            .height(32)
            .borderRadius(9)
            .fontSize(11)
            .backgroundColor(Theme.accentLight())
            .fontColor(Theme.accent())
            .padding({ left: 14, right: 14 })
            .enabled(this.checking.length === 0)
            .onClick(() => {
              this.checkAll();
            })
        }
        .width('100%')

        if (this.progressText.length > 0) {
          Row({ space: 8 }) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color(Theme.accent())
            Text(this.progressText)
              .fontSize(10)
              .fontColor($r('app.color.pcl_text_secondary'))
          }
          .width('100%')
          .padding(10)
          .backgroundColor($r('app.color.pcl_input'))
          .borderRadius(8)
        }

        Text('推荐列表内置，人数与版本来自 mcsrvstat.us 实时查询。查询为串行并间隔 1 秒，避免触发免费接口的频率限制。')
          .fontSize(10)
          .lineHeight(16)
          .fontColor($r('app.color.pcl_text_hint'))
          .width('100%')

        // 添加自定义服务器
        PclCard() {
          Column({ space: 8 }) {
            Text('添加服务器')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.pcl_text_primary'))
              .width('100%')
            PclInput({
              placeholder: '备注名（可留空）',
              text: this.newName,
              onTextChange: (v: string) => {
                this.newName = v;
              }
            })
            PclInput({
              placeholder: '地址，如 play.example.com:25565',
              text: this.newAddr,
              onTextChange: (v: string) => {
                this.newAddr = v;
              }
            })
            Row() {
              Blank()
              Button('添加')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor(Theme.accent())
                .fontColor(Theme.onAccent())
                .padding({ left: 16, right: 16 })
                .onClick(() => {
                  this.addCustom();
                })
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        if (this.allServers().length === 0) {
          PclCard() {
            PclEmpty({ text: '暂无服务器' })
          }
        } else {
          ForEach(this.allServers(), (entry: ServerEntry) => {
            PclCard() {
              Column() {
                Row({ space: 8 }) {
                  Text(entry.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.pcl_text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  PclTag({ text: entry.note, tone: entry.builtin ? 'primary' : 'muted' })
                  Blank()
                }
                .width('100%')

                Text(entry.address)
                  .fontSize(10)
                  .fontColor($r('app.color.pcl_text_hint'))
                  .width('100%')
                  .margin({ top: 2 })

                this.statusLine(entry.address)

                Row({ space: 8 }) {
                  Button(this.checking === entry.address ? '查询中…' : '刷新')
                    .type(ButtonType.Normal)
                    .height(30)
                    .borderRadius(8)
                    .fontSize(11)
                    .backgroundColor(Theme.accentLight())
                    .fontColor(Theme.accent())
                    .padding({ left: 14, right: 14 })
                    .enabled(this.checking.length === 0)
                    .onClick(() => {
                      this.checkOne(entry);
                    })
                  Button('复制地址')
                    .type(ButtonType.Normal)
                    .height(30)
                    .borderRadius(8)
                    .fontSize(11)
                    .backgroundColor($r('app.color.pcl_input'))
                    .fontColor($r('app.color.pcl_text_primary'))
                    .padding({ left: 14, right: 14 })
                    .onClick(() => {
                      this.copyAddress(entry.address);
                    })
                  Blank()
                  if (!entry.builtin) {
                    Button('移除')
                      .type(ButtonType.Normal)
                      .height(30)
                      .borderRadius(8)
                      .fontSize(11)
                      .backgroundColor('#FDECEC')
                      .fontColor($r('app.color.pcl_error'))
                      .padding({ left: 12, right: 12 })
                      .onClick(() => {
                        this.removeCustom(entry);
                      })
                  }
                }
                .width('100%')
                .margin({ top: 8 })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }, (entry: ServerEntry) => entry.id)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }
}
