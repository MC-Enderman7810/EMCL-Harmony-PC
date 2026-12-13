import { InstalledVersion, VersionSummary, Settings, emptySettings, DownloadTask } from '../model/Types';
import { Core, K_INSTALLED, K_ONLINE, K_SETTINGS } from '../model/Core';
import { PclCard, PclButton, PclTag, PclEmpty } from '../components/Widgets';
import { Downloads } from '../service/Downloads';
import { VersionInstaller } from '../service/VersionInstaller';
import { AssetInstaller } from '../service/AssetInstaller';
import { MinecraftService } from '../service/MinecraftService';
import { VersionMeta, ResolvedVersion } from '../service/VersionMeta';
import { VersionLoader } from '../service/VersionLoader';
import { FabricInstaller } from '../service/FabricInstaller';
import { ModpackInstaller } from '../service/ModpackInstaller';
import { ForgeInstaller, ForgeInstallResult } from '../service/ForgeInstaller';
import { OptiFineInstaller } from '../service/OptiFineInstaller';
import { NeoForgeInstaller, NeoForgeInstallResult } from '../service/NeoForgeInstaller';
import { IntegrityChecker, CheckReport } from '../service/IntegrityChecker';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { Toast } from '../utils/Toast';
import { Theme } from '../utils/Theme';

/**
 * 版本管理页。
 * 「已安装」读本地目录，「在线」拉官方清单，两者都可以直接展开版本卡片。
 */
@Component
export struct VersionView {
  @StorageLink(K_INSTALLED) installed: InstalledVersion[] = [];
  @StorageLink(K_ONLINE) online: VersionSummary[] = [];
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();

  @State tab: number = 0;
  @State loading: boolean = false;
  @State isWide: boolean = false;
  @State errorText: string = '';

  private shownCount(): number {
    return this.online.length;
  }

  private async fetchOnline(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.errorText = '';
    try {
      await Core.fetchOnlineVersions();
      Toast.show(this.getUIContext(), '版本清单已更新');
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
      Core.log('error', err.message);
    } finally {
      this.loading = false;
    }
  }

  private async download(v: VersionSummary): Promise<void> {
    const dir: string = this.settings.gameDir;
    if (dir.length === 0) {
      Toast.show(this.getUIContext(), '游戏目录未设置');
      return;
    }
    Toast.show(this.getUIContext(), '开始安装：' + v.id);
    await VersionInstaller.install(v.id, v.url, dir);
    await Core.scanInstalled();
    Toast.show(this.getUIContext(), v.id + ' 安装结束，进度见下载页');
  }

  /** 补全 assets：语言、音效、贴图等，通常数千个文件 */
  private async fillAssets(v: InstalledVersion): Promise<void> {
    const jsonPath: string = v.dir + '/' + v.id + '.json';
    if (!MinecraftService.exists(jsonPath)) {
      Toast.show(this.getUIContext(), '缺少版本 JSON，请重新安装该版本');
      return;
    }
    const resolved: ResolvedVersion | undefined =
      VersionLoader.resolve(this.settings.gameDir + '/versions', v.id);
    if (resolved === undefined) {
      Toast.show(this.getUIContext(), '版本 JSON 无法解析');
      return;
    }
    if (resolved.assetIndex === undefined) {
      Toast.show(this.getUIContext(), '该版本没有资源索引，无法补全');
      return;
    }
    Toast.show(this.getUIContext(), '开始补全资源文件，进度见下载页');
    await AssetInstaller.ensureAssets(v.id, this.settings.gameDir, resolved.assetIndex);
    Toast.show(this.getUIContext(), '资源文件处理结束');
  }

  /** 为原版版本安装最新稳定版 Fabric，并补齐继承链上的库 */
  private async installFabric(v: InstalledVersion): Promise<void> {
    if (v.loader !== '原版') {
      Toast.show(this.getUIContext(), '只能在原版版本上安装加载器');
      return;
    }
    Toast.show(this.getUIContext(), '正在获取 Fabric 加载器…');
    try {
      const newId: string = await FabricInstaller.installStable(v.id, this.settings.gameDir);
      Toast.show(this.getUIContext(), '已写入 ' + newId + '，开始补齐库文件');
      await VersionInstaller.fillLibraries(newId, this.settings.gameDir);
      let apiMessage: string = '';
      try {
        apiMessage = await FabricInstaller.ensureApi(v.id, this.settings.gameDir);
      } catch (e) {
        apiMessage = (e as Error).message;
      }
      await Core.scanInstalled();
      Toast.show(this.getUIContext(), newId + ' installed' + (apiMessage.length > 0 ? '; ' + apiMessage : ''));
    } catch (e) {
      const err: Error = e as Error;
      Toast.show(this.getUIContext(), err.message);
    }
  }

  /** 导入 Modrinth 整合包（.mrpack） */
  private async importModpack(): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const msg: string = await ModpackInstaller.importPack(ctx, this.settings);
      if (msg.length === 0) {
        return;
      }
      await Core.scanInstalled();
      Toast.show(this.getUIContext(), msg);
    } catch (e) {
      const err: Error = e as Error;
      Toast.show(this.getUIContext(), err.message);
    }
  }

  /** 为原版版本安装 Forge：旧版可完整装好，现代版只做到版本与库就位 */
  private async installForge(v: InstalledVersion): Promise<void> {
    if (v.loader !== '原版') {
      Toast.show(this.getUIContext(), '只能在原版版本上安装加载器');
      return;
    }
    Toast.show(this.getUIContext(), '正在查询 Forge 版本…');
    try {
      const r: ForgeInstallResult = await ForgeInstaller.install(v.id, this.settings.gameDir);
      await Core.scanInstalled();
      if (r.status === 'complete') {
        let optiMessage: string = '';
        try {
          optiMessage = await OptiFineInstaller.ensureForgeMod(v.id, this.settings.gameDir);
        } catch (e) {
          optiMessage = (e as Error).message;
        }
        Toast.show(this.getUIContext(), r.message + (optiMessage.length > 0 ? '; ' + optiMessage : ''));
        return;
      }
      this.getUIContext().showAlertDialog({
        title: r.status === 'partial' ? 'Forge 只完成了一半' : 'Forge 安装失败',
        message: r.message,
        confirm: {
          value: '知道了',
          action: () => {
          }
        }
      });
    } catch (e) {
      const err: Error = e as Error;
      Toast.show(this.getUIContext(), err.message);
    }
  }

  /** 为原版版本安装 NeoForge（processor 需要 JVM，会如实报告状态） */
  private async installNeoForge(v: InstalledVersion): Promise<void> {
    if (v.loader !== '原版') {
      Toast.show(this.getUIContext(), '只能在原版版本上安装加载器');
      return;
    }
    Toast.show(this.getUIContext(), '正在查询 NeoForge 版本…');
    try {
      const r: NeoForgeInstallResult = await NeoForgeInstaller.install(v.id, this.settings.gameDir);
      await Core.scanInstalled();
      if (r.status === 'complete') {
        Toast.show(this.getUIContext(), r.message);
        return;
      }
      this.getUIContext().showAlertDialog({
        title: r.status === 'partial' ? 'NeoForge 只完成了一半' : 'NeoForge 安装失败',
        message: r.message,
        confirm: {
          value: '知道了',
          action: () => {
          }
        }
      });
    } catch (e) {
      const err: Error = e as Error;
      Toast.show(this.getUIContext(), err.message);
    }
  }

  /** 校验文件完整性并给出可读报告 */
  private async checkVersion(v: InstalledVersion): Promise<void> {
    Toast.show(this.getUIContext(), '正在校验 ' + v.id + '…');
    try {
      const r: CheckReport = await IntegrityChecker.check(v.id, this.settings);
      this.getUIContext().showAlertDialog({
        title: r.ok ? '校验通过' : '发现文件缺失',
        message: r.summary,
        confirm: {
          value: '知道了',
          action: () => {
          }
        }
      });
    } catch (e) {
      const err: Error = e as Error;
      Toast.show(this.getUIContext(), err.message);
    }
  }

  /** 自动补齐缺失的库与资源 */
  private async repairVersion(v: InstalledVersion): Promise<void> {
    Toast.show(this.getUIContext(), '开始修复 ' + v.id + '…');
    try {
      await VersionInstaller.fillLibraries(v.id, this.settings.gameDir);
      const resolved: ResolvedVersion | undefined =
        VersionLoader.resolve(this.settings.gameDir + '/versions', v.id);
      if (resolved !== undefined && resolved.assetIndex !== undefined) {
        await AssetInstaller.ensureAssets(v.id, this.settings.gameDir, resolved.assetIndex);
      }
      Toast.show(this.getUIContext(), '修复结束，建议再校验一次');
    } catch (e) {
      const err: Error = e as Error;
      Toast.show(this.getUIContext(), err.message);
    }
  }

  private confirmRemove(v: InstalledVersion): void {
    this.getUIContext().showAlertDialog({
      title: '移除版本记录',
      message: '仅从列表移除「' + v.id + '」，不会删除磁盘文件。',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '移除',
        fontColor: '#D64545',
        action: () => {
          Core.removeInstalled(v.id);
        }
      }
    });
  }

  @Builder
  tabBar() {
    Row() {
      Text('已安装')
        .fontSize(13)
        .fontColor(this.tab === 0 ? Theme.onAccent() : $r('app.color.pcl_text_secondary'))
        .backgroundColor(this.tab === 0 ? Theme.accent() : Color.Transparent)
        .borderRadius(8)
        .padding({ left: 14, right: 14, top: 7, bottom: 7 })
        .onClick(() => {
          this.tab = 0;
        })
      Text('在线版本')
        .fontSize(13)
        .fontColor(this.tab === 1 ? Theme.onAccent() : $r('app.color.pcl_text_secondary'))
        .backgroundColor(this.tab === 1 ? Theme.accent() : Color.Transparent)
        .borderRadius(8)
        .padding({ left: 14, right: 14, top: 7, bottom: 7 })
        .margin({ left: 4 })
        .onClick(() => {
          this.tab = 1;
        })
      Blank()
    }
    .width('100%')
    .padding(4)
    .backgroundColor($r('app.color.pcl_card'))
    .borderRadius(10)
  }

  @Builder
  installedList() {
    if (this.installed.length === 0) {
      PclCard() {
        Column() {
          PclEmpty({ text: '还没有已安装的版本\n可以切到「在线版本」下载' })
          PclButton({
            label: '扫描本地目录',
            kind: 'ghost',
            btnHeight: 40,
            onTap: () => {
              Core.scanInstalled();
              Toast.show(this.getUIContext(), '已重新扫描');
            }
          })
        }
        .width('100%')
      }
    } else {
      ForEach(this.installed, (v: InstalledVersion) => {
        PclCard() {
          Column() {
            Row({ space: 8 }) {
              Text(v.id)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.pcl_text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              PclTag({ text: v.loader, tone: v.loader === '原版' ? 'muted' : 'primary' })
              if (v.id === this.settings.activeVersionId) {
                PclTag({ text: '当前', tone: 'primary' })
              }
            }
            .width('100%')

            Text(v.dir)
              .fontSize(10)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
              .margin({ top: 4 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Flex({ wrap: FlexWrap.Wrap }) {
              Button('设为当前')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor(Theme.accentLight())
                .fontColor(Theme.accent())
                .padding({ left: 12, right: 12 })
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  Core.selectVersion(v.id);
                  Toast.show(this.getUIContext(), '已选择 ' + v.id);
                })
              Button('补全资源')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor(Theme.accent())
                .fontColor(Theme.onAccent())
                .padding({ left: 12, right: 12 })
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.fillAssets(v);
                })
              Button('装 Fabric')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_primary'))
                .padding({ left: 12, right: 12 })
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.installFabric(v);
                })
              Button('装 Forge')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_primary'))
                .padding({ left: 12, right: 12 })
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.installForge(v);
                })
              Button('装 NeoForge')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_primary'))
                .padding({ left: 12, right: 12 })
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.installNeoForge(v);
                })
              Button('校验')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_primary'))
                .padding({ left: 12, right: 12 })
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.checkVersion(v);
                })
              Button('修复')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_primary'))
                .padding({ left: 12, right: 12 })
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.repairVersion(v);
                })
              Button('移除记录')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_secondary'))
                .padding({ left: 12, right: 12 })
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.confirmRemove(v);
                })
            }
            .width('100%')
            .margin({ bottom: -8 })
            .margin({ top: 10 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }, (v: InstalledVersion) => v.id)
    }
  }

  @Builder
  onlineList() {
    PclCard() {
      Column({ space: 8 }) {
        Row() {
          Column() {
            Text('版本清单')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.pcl_text_primary'))
            Text('下载源：' + (this.settings.downloadSource === 'mojang' ? 'Mojang 官方' : 'BMCLAPI 镜像'))
              .fontSize(10)
              .fontColor($r('app.color.pcl_text_hint'))
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Button(this.loading ? '获取中…' : '获取清单')
            .type(ButtonType.Normal)
            .height(34)
            .borderRadius(9)
            .fontSize(12)
            .backgroundColor(Theme.accentLight())
            .fontColor(Theme.accent())
            .padding({ left: 14, right: 14 })
            .enabled(!this.loading)
            .onClick(() => {
              this.fetchOnline();
            })
        }
        .width('100%')

        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(11)
            .lineHeight(17)
            .fontColor($r('app.color.pcl_error'))
            .width('100%')
            .padding(10)
            .backgroundColor('#FDECEC')
            .borderRadius(8)
        }

        if (this.online.length === 0) {
          PclEmpty({ text: '点击「获取清单」从服务器读取全部版本' })
        } else {
          Text('共 ' + this.online.length + ' 个版本，展示前 ' + this.shownCount() + ' 个')
            .fontSize(10)
            .fontColor($r('app.color.pcl_text_hint'))
            .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }

    ForEach(this.online.slice(0, this.shownCount()), (v: VersionSummary) => {
      Row({ space: 10 }) {
        Column() {
          Row({ space: 6 }) {
            Text(v.id)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.pcl_text_primary'))
            PclTag({
              text: v.type === 'release' ? '正式版' : (v.type === 'snapshot' ? '快照' : v.type),
              tone: v.type === 'release' ? 'primary' : 'muted'
            })
          }
          Text(v.releaseTime.substring(0, 10))
            .fontSize(10)
            .fontColor($r('app.color.pcl_text_hint'))
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('下载')
          .type(ButtonType.Normal)
          .height(30)
          .borderRadius(8)
          .fontSize(11)
          .backgroundColor(Theme.accent())
          .fontColor(Theme.onAccent())
          .padding({ left: 12, right: 12 })
          .onClick(() => {
            this.download(v);
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .backgroundColor($r('app.color.pcl_card'))
      .borderRadius(12)
    }, (v: VersionSummary) => v.id)
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Text('版本管理')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.pcl_text_primary'))
          Blank()
          Text(this.installed.length + ' 个已安装')
            .fontSize(11)
            .fontColor($r('app.color.pcl_text_hint'))
        }
        .width('100%')

        Row() {
          Button('导入整合包')
            .type(ButtonType.Normal)
            .height(32)
            .borderRadius(9)
            .fontSize(11)
            .backgroundColor(Theme.accent())
            .fontColor(Theme.onAccent())
            .padding({ left: 14, right: 14 })
            .onClick(() => {
              this.importModpack();
            })
          Text('.mrpack 会自动装版本与加载器')
            .fontSize(9)
            .fontColor($r('app.color.pcl_text_hint'))
            .margin({ left: 8 })
          Blank()
        }
        .width('100%')

        this.tabBar()

        if (this.tab === 0) {
          this.installedList()
        } else {
          this.onlineList()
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
