import { Settings, emptySettings } from '../model/Types';
import { Core, K_SETTINGS, K_RUNTIME, K_RUNTIME_NOTE } from '../model/Core';
import { PclCard, PclSectionTitle, PclInfoRow, PclInput } from '../components/Widgets';
import { Clipboard } from '../utils/Clipboard';
import { Toast } from '../utils/Toast';
import { MinecraftService } from '../service/MinecraftService';
import { GameDirs } from '../model/GameDirs';
import { Theme } from '../utils/Theme';
import { PersonalizePanel } from '../components/PersonalizePanel';
import { RuntimePanel } from '../components/RuntimePanel';
import { JvmOptions, GcChoice } from '../service/JvmOptions';
import { NativeJre } from '../service/NativeJre';

/**
 * 设置页。
 * 所有改动即时生效并持久化，避免「改了没保存」这类启动器常见坑。
 */
@Component
export struct SettingsView {
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();
  @StorageLink(K_RUNTIME) runtimeReady: boolean = false;
  @StorageLink(K_RUNTIME_NOTE) runtimeNote: string = '';

  @State jvmArgsDraft: string = '';
  @State diskMb: number = 0;
  @State isWide: boolean = false;
  /** 设备物理内存 MB，0 表示未取到 */
  @State deviceMemMb: number = 0;

  aboutToAppear(): void {
    this.jvmArgsDraft = this.settings.jvmArgs;
    this.deviceMemMb = NativeJre.sysInfo().totalMemMb;
    this.refreshDisk();
  }

  private refreshDisk(): void {
    this.diskMb = MinecraftService.dirSizeMb(this.settings.gameDir);
  }

  private async copyDir(): Promise<void> {
    const ok: boolean = await Clipboard.copy(this.settings.gameDir);
    Toast.show(this.getUIContext(), ok ? '目录路径已复制' : '复制失败');
  }

  private async setMemory(max: boolean, value: number): Promise<void> {
    await Core.patchSettings((s: Settings) => {
      if (max) {
        s.maxMemoryMb = value;
        if (s.minMemoryMb > value) {
          s.minMemoryMb = value;
        }
      } else {
        s.minMemoryMb = value;
        if (s.maxMemoryMb < value) {
          s.maxMemoryMb = value;
        }
      }
    });
  }

  /** 当前 GC 的说明文字 */
  private gcNote(): string {
    const list: GcChoice[] = JvmOptions.choices();
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === this.settings.jvmGc) {
        return list[i].note;
      }
    }
    return '';
  }

  /** 参数体检（内存超限、重复参数等） */
  private jvmWarnings(): string[] {
    return JvmOptions.warnings(this.settings, NativeJre.sysInfo().totalMemMb);
  }

  build() {
    Scroll() {      Column({ space: 12 }) {
        Text('设置')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.pcl_text_primary'))
          .width('100%')

        // 运行时状态（原生宿主，可安装 JRE 并测试加载）
        RuntimePanel()

        // 游戏目录
        PclCard() {
          Column() {
            PclSectionTitle({ title: '游戏目录', subtitle: this.diskMb + ' MB' })
            Text(this.settings.gameDir)
              .fontSize(10)
              .lineHeight(16)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
            Row({ space: 8 }) {
              Button('复制路径')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_primary'))
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  this.copyDir();
                })
              Button('重新扫描版本')
                .type(ButtonType.Normal)
                .height(32)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor(Theme.accentLight())
                .fontColor(Theme.accent())
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  Core.scanInstalled();
                  this.refreshDisk();
                  Toast.show(this.getUIContext(), '扫描完成');
                })
              Blank()
            }
            .width('100%')
            .margin({ top: 10 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        // 版本隔离
        PclCard() {
          Column() {
            Row() {
              Column() {
                Text('版本隔离')
                  .fontSize(13)
                  .fontColor($r('app.color.pcl_text_primary'))
                Text('开启后每个版本的 mods / saves / resourcepacks 独立，互不污染；库与资源仍共享')
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor($r('app.color.pcl_text_hint'))
                  .margin({ top: 3 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.settings.isolationMode })
                .selectedColor(Theme.accent())
                .onChange((isOn: boolean) => {
                  Core.patchSettings((s: Settings) => {
                    s.isolationMode = isOn;
                  });
                })
            }
            .width('100%')
            Text('当前生效目录：' + GameDirs.instance(this.settings, this.settings.activeVersionId))
              .fontSize(9)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
              .margin({ top: 8 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        // 内存
        PclCard() {
          Column() {
            PclSectionTitle({
              title: '内存分配',
              subtitle: this.settings.minMemoryMb + ' ~ ' + this.settings.maxMemoryMb + ' MB'
            })

            Text('最大内存')
              .fontSize(12)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
            Slider({
              value: this.settings.maxMemoryMb,
              min: 512,
              max: 8192,
              step: 256,
              style: SliderStyle.OutSet
            })
              .width('100%')
              .selectedColor(Theme.accent())
              .trackColor($r('app.color.pcl_input'))
              .onChange((value: number, mode: SliderChangeMode) => {
                if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                  this.setMemory(true, Math.round(value));
                }
              })

            Text('最小内存')
              .fontSize(12)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
              .margin({ top: 10 })
            Slider({
              value: this.settings.minMemoryMb,
              min: 256,
              max: 4096,
              step: 256,
              style: SliderStyle.OutSet
            })
              .width('100%')
              .selectedColor(Theme.accent())
              .trackColor($r('app.color.pcl_input'))
              .onChange((value: number, mode: SliderChangeMode) => {
                if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                  this.setMemory(false, Math.round(value));
                }
              })

            if (this.deviceMemMb > 0) {
              Text('设备共 ' + this.deviceMemMb + ' MB，建议最大内存不超过 ' +
                Math.round(this.deviceMemMb * 0.75) + ' MB；再高容易在生成区块时被系统回收')
                .fontSize(9)
                .lineHeight(14)
                .fontColor($r('app.color.pcl_text_hint'))
                .width('100%')
                .margin({ top: 10 })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        // 主题与配色（个性化已并入设置页）
        PersonalizePanel()

        // 下载源
        PclCard() {
          Column() {
            PclSectionTitle({
              title: '下载源',
              subtitle: this.settings.downloadSource === 'mojang' ? '官方' : 'BMCLAPI'
            })
            Row({ space: 8 }) {
              Text('Mojang 官方')
                .fontSize(12)
                .fontColor(this.settings.downloadSource === 'mojang'
                  ? Theme.accent() : $r('app.color.pcl_text_secondary'))
                .backgroundColor(this.settings.downloadSource === 'mojang'
                  ? Theme.accentLight() : $r('app.color.pcl_input'))
                .borderRadius(8)
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .onClick(() => {
                  Core.patchSettings((s: Settings) => {
                    s.downloadSource = 'mojang';
                  });
                })
              Text('BMCLAPI 镜像')
                .fontSize(12)
                .fontColor(this.settings.downloadSource === 'bmclapi'
                  ? Theme.accent() : $r('app.color.pcl_text_secondary'))
                .backgroundColor(this.settings.downloadSource === 'bmclapi'
                  ? Theme.accentLight() : $r('app.color.pcl_input'))
                .borderRadius(8)
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .onClick(() => {
                  Core.patchSettings((s: Settings) => {
                    s.downloadSource = 'bmclapi';
                  });
                })
              Blank()
            }
            .width('100%')
            Text('国内网络建议用 BMCLAPI 镜像，拉取版本清单更快。')
              .fontSize(10)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
              .margin({ top: 8 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        // JVM 参数
        PclCard() {
          Column() {
            PclSectionTitle({
              title: 'JVM 参数',
              subtitle: JvmOptions.nameOf(this.settings.jvmGc) + ' · 最大 ' + this.settings.maxMemoryMb + ' MB'
            })

            Text('垃圾回收器')
              .fontSize(11)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(JvmOptions.choices(), (g: GcChoice) => {
                Text(g.name)
                  .fontSize(11)
                  .fontColor(this.settings.jvmGc === g.id
                    ? Theme.accent() : $r('app.color.pcl_text_secondary'))
                  .backgroundColor(this.settings.jvmGc === g.id
                    ? Theme.accentLight() : $r('app.color.pcl_input'))
                  .borderRadius(8)
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .margin({ right: 6, top: 6 })
                  .onClick(() => {
                    Core.patchSettings((s: Settings) => {
                      s.jvmGc = g.id;
                    });
                  })
              }, (g: GcChoice) => g.id)
            }
            .width('100%')

            Text(this.gcNote())
              .fontSize(9)
              .lineHeight(14)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')

            Text('额外参数')
              .fontSize(11)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
              .margin({ top: 12 })
            PclInput({
              placeholder: '-XX:+UseG1GC -Dfile.encoding=UTF-8',
              text: this.jvmArgsDraft,
              onTextChange: (v: string) => {
                this.jvmArgsDraft = v;
              }
            })
            Row({ space: 8 }) {
              Button('保存参数')
                .type(ButtonType.Normal)
                .height(34)
                .borderRadius(9)
                .fontSize(12)
                .backgroundColor(Theme.accentLight())
                .fontColor(Theme.accent())
                .padding({ left: 14, right: 14 })
                .onClick(() => {
                  Core.patchSettings((s: Settings) => {
                    s.jvmArgs = this.jvmArgsDraft;
                  });
                  Toast.show(this.getUIContext(), '已保存');
                })
              Button('填入推荐')
                .type(ButtonType.Normal)
                .height(34)
                .borderRadius(9)
                .fontSize(12)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_primary'))
                .padding({ left: 14, right: 14 })
                .onClick(() => {
                  this.jvmArgsDraft = JvmOptions.recommend();
                  Core.patchSettings((s: Settings) => {
                    s.jvmArgs = this.jvmArgsDraft;
                  });
                  Toast.show(this.getUIContext(), '已填入推荐参数');
                })
              Blank()
            }
            .width('100%')
            .margin({ top: 8 })

            Text('实际传给 JVM：' + JvmOptions.buildText(this.settings))
              .fontSize(9)
              .lineHeight(14)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
              .margin({ top: 12 })
              .maxLines(4)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            ForEach(this.jvmWarnings(), (w: string) => {
              Text('· ' + w)
                .fontSize(9)
                .lineHeight(14)
                .fontColor($r('app.color.pcl_error'))
                .width('100%')
                .margin({ top: 4 })
            }, (w: string) => w)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        // 微软 client id
        PclCard() {
          Column() {
            PclSectionTitle({ title: '微软登录 client id', subtitle: '高级' })
            PclInput({
              placeholder: '00000000402b5328',
              text: this.settings.msClientId,
              onTextChange: (v: string) => {
                Core.patchSettings((s: Settings) => {
                  s.msClientId = v;
                });
              }
            })
            Text('默认使用 Minecraft 启动器的公开 client id，可直接登录。' +
              '若你有自己的 Azure 应用注册，可填自己的 client id。')
              .fontSize(10)
              .lineHeight(16)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
              .margin({ top: 8 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        PclCard() {
          Column() {
            Row() {
              Column() {
                Text('启动后自动退出启动器')
                  .fontSize(13)
                  .fontColor($r('app.color.pcl_text_primary'))
                Text('游戏进程接手后释放启动器占用的内存')
                  .fontSize(10)
                  .fontColor($r('app.color.pcl_text_hint'))
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.settings.hideAfterLaunch })
                .selectedColor(Theme.accent())
                .onChange((isOn: boolean) => {
                  Core.patchSettings((s: Settings) => {
                    s.hideAfterLaunch = isOn;
                  });
                })
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        PclCard() {
          Column() {
            PclSectionTitle({ title: '当前配置快照' })
            PclInfoRow({ label: '最大内存', value: this.settings.maxMemoryMb + ' MB' })
            PclInfoRow({ label: '最小内存', value: this.settings.minMemoryMb + ' MB' })
            PclInfoRow({ label: '下载源', value: this.settings.downloadSource })
            PclInfoRow({ label: '启动后自动退出', value: this.settings.hideAfterLaunch ? '开启' : '关闭' })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 1000 })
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
