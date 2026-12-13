import { common } from '@kit.AbilityKit';
import { Settings, emptySettings } from '../model/Types';
import { Core, K_SETTINGS } from '../model/Core';
import { PclCard, PclSectionTitle } from '../components/Widgets';
import { Theme, AccentPreset, K_ACCENT } from '../utils/Theme';
import { HolidayPresetOption, holidayPresets } from '../model/Holiday';
import { Toast } from '../utils/Toast';
import { BackgroundStore } from '../service/BackgroundStore';

/**
 * 个性化面板：主题色 + 深浅色模式。
 *
 * 以面板形式内嵌在「设置」页里，不再单独占一个导航位。
 * 强调色存在 AppStorage 的 K_ACCENT 中，本面板订阅了该键所以改完立即刷新；
 * 侧栏（Index）也订阅了同一键，因此全局同步生效。
 */
@Component
export struct PersonalizePanel {
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();
  @StorageLink(K_ACCENT) accent: string = '#2F7FD1';

  private async applyAccent(color: string): Promise<void> {
    Core.put(K_ACCENT, color);
    await Core.patchSettings((s: Settings) => {
      s.accent = color;
    });
    Toast.show(this.getUIContext(), '主题色已更新');
  }

  private async applyMode(mode: string): Promise<void> {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    Core.applyColorMode(ctx, mode);
    await Core.patchSettings((s: Settings) => {
      s.colorMode = mode;
    });
  }

  private async pickBackground(): Promise<void> {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const path: string = await BackgroundStore.pick(ctx);
      if (path.length === 0) {
        return;
      }
      const old: string = this.settings.customBackground;
      await Core.patchSettings((s: Settings) => {
        s.customBackground = path;
      });
      BackgroundStore.remove(old);
      Toast.show(this.getUIContext(), '首页背景已更新');
    } catch (e) {
      Toast.show(this.getUIContext(), (e as Error).message);
    }
  }

  private async clearBackground(): Promise<void> {
    const old: string = this.settings.customBackground;
    await Core.patchSettings((s: Settings) => {
      s.customBackground = '';
    });
    BackgroundStore.remove(old);
    Toast.show(this.getUIContext(), '已恢复节日图片');
  }

  @Builder
  modeChip(label: string, key: string) {
    Text(label)
      .fontSize(12)
      .fontColor(this.settings.colorMode === key ? Theme.onAccent() : $r('app.color.pcl_text_secondary'))
      .backgroundColor(this.settings.colorMode === key ? Theme.accent() : $r('app.color.pcl_input'))
      .borderRadius(8)
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .onClick(() => {
        this.applyMode(key);
      })
  }


  @Builder
  holidayPresetCard(p: HolidayPresetOption) {
    Column({ space: 4 }) {
      if (p.image.length > 0) {
        Image($rawfile(p.image))
          .width('100%')
          .height(46)
          .objectFit(ImageFit.Cover)
          .borderRadius(7)
      } else {
        Column()
          .width('100%')
          .height(46)
          .borderRadius(7)
          .backgroundColor($r('app.color.pcl_input'))
      }
      Text(p.name)
        .fontSize(9)
        .fontColor(this.settings.holidayPreset === p.id
          ? Theme.accent() : $r('app.color.pcl_text_secondary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .padding(5)
    .borderRadius(9)
    .border({
      width: this.settings.holidayPreset === p.id ? 2 : 1,
      color: this.settings.holidayPreset === p.id ? Theme.accent() : $r('app.color.pcl_divider')
    })
    .backgroundColor($r('app.color.pcl_card'))
    .onClick(() => {
      Core.patchSettings((s: Settings) => {
        s.holidayPreset = p.id;
      });
      Toast.show(this.getUIContext(), p.id === 'auto' ? '节日图片将自动跟随日期' : '节日主页图片已更新');
    })
  }

  @Builder
  swatch(p: AccentPreset) {
    Column() {
      Stack() {
        Circle()
          .width(40)
          .height(40)
          .fill(p.color)
        if (this.accent.toLowerCase() === p.color.toLowerCase()) {
          Text('✓')
            .fontSize(18)
            .fontColor('#FFFFFF')
            .fontWeight(FontWeight.Bold)
        }
      }
      .width(40)
      .height(40)

      Text(p.name)
        .fontSize(9)
        .fontColor($r('app.color.pcl_text_secondary'))
        .margin({ top: 4 })
    }
    .alignItems(HorizontalAlign.Center)
    .width(56)
    .onClick(() => {
      this.applyAccent(p.color);
    })
  }

  build() {
    Column({ space: 10 }) {
      PclCard() {
        Column({ space: 10 }) {
          PclSectionTitle({ title: '主题色', subtitle: '影响按钮、导航与强调文字' })
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
            ForEach(Theme.presets(), (p: AccentPreset) => {
              this.swatch(p)
            }, (p: AccentPreset) => p.key)
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      PclCard() {
        Column({ space: 10 }) {
          PclSectionTitle({ title: '深浅色模式' })
          Row({ space: 8 }) {
            this.modeChip('跟随系统', 'follow')
            this.modeChip('浅色', 'light')
            this.modeChip('深色', 'dark')
            Blank()
          }
          .width('100%')
          Text('由系统统一切换，界面颜色资源自动适配，无需重启。深色模式取自 resources/dark 的颜色定义。')
            .fontSize(10)
            .lineHeight(16)
            .fontColor($r('app.color.pcl_text_hint'))
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }


      PclCard() {
        Column({ space: 8 }) {
          PclSectionTitle({ title: '节日主页图片', subtitle: '按本机日期自动切换，也可固定选择' })
          Grid() {
            ForEach(holidayPresets(), (p: HolidayPresetOption) => {
              GridItem() {
                this.holidayPresetCard(p)
              }
            }, (p: HolidayPresetOption) => p.id)
          }
          .columnsTemplate('1fr 1fr 1fr')
          .columnsGap(6)
          .rowsGap(6)
          .width('100%')
          Text('图片来自 Pexels，仅保存在应用资源中，不会上传网络。公祭日自动使用素色黑白样式。')
            .fontSize(9)
            .lineHeight(14)
            .fontColor($r('app.color.pcl_text_hint'))
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }


      PclCard() {
        Column({ space: 10 }) {
          PclSectionTitle({ title: '自定义首页背景', subtitle: '从相册选择本地图片，仅保存在本机' })
          Row({ space: 8 }) {
            Button('选择本地图片')
              .type(ButtonType.Normal)
              .height(36)
              .borderRadius(9)
              .fontSize(12)
              .backgroundColor(Theme.accent())
              .fontColor(Theme.onAccent())
              .onClick(() => {
                this.pickBackground();
              })
            if (this.settings.customBackground.length > 0) {
              Button('恢复节日图片')
                .type(ButtonType.Normal)
                .height(36)
                .borderRadius(9)
                .fontSize(12)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_primary'))
                .onClick(() => {
                  this.clearBackground();
                })
            }
            Blank()
          }
          .width('100%')
          Text(this.settings.customBackground.length > 0
            ? '当前使用自定义图片；首页优先显示它，删除后回到节日图片。'
            : '未选择自定义图片，首页使用上方节日主页图片预设。')
            .fontSize(9)
            .lineHeight(14)
            .fontColor($r('app.color.pcl_text_hint'))
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      PclCard() {
        Column({ space: 10 }) {
          PclSectionTitle({ title: '预览', subtitle: '用当前主题色渲染' })
          Row({ space: 8 }) {
            Text('主要按钮')
              .fontSize(12)
              .fontColor(Theme.onAccent())
              .backgroundColor(Theme.accent())
              .borderRadius(10)
              .padding({ left: 16, right: 16, top: 10, bottom: 10 })
            Text('次要标签')
              .fontSize(12)
              .fontColor(Theme.accent())
              .backgroundColor(Theme.accentLight())
              .borderRadius(8)
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            Blank()
          }
          .width('100%')
          Progress({ value: 62, total: 100, type: ProgressType.Linear })
            .width('100%')
            .height(6)
            .color(Theme.accent())
            .backgroundColor($r('app.color.pcl_divider'))
          Text('主题色会写入设置并在下次启动时恢复；淡色版本用 12% 不透明度叠加，深浅背景下都不会过曝。')
            .fontSize(10)
            .lineHeight(16)
            .fontColor($r('app.color.pcl_text_hint'))
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
