import { common } from '@kit.AbilityKit';
import { Account, Settings, emptySettings, ACC_MICROSOFT, ACC_THIRD } from '../model/Types';
import { DefaultSkin, DefaultSkins } from '../model/DefaultSkins';
import { K_ACCOUNTS, K_SETTINGS } from '../model/Core';
import { PclCard, PclSectionTitle, PclTag, PclAvatar, PclEmpty, PclButton } from '../components/Widgets';
import { SkinService, SkinInfo } from '../service/SkinService';
import { Theme } from '../utils/Theme';
import { Toast } from '../utils/Toast';

/**
 * 皮肤页。
 *
 * 预览用的是「整张贴图按比例偏移 + 裁切」的正交投影，
 * 不是三维模型——够用且不引入渲染管线：头正面取 (1/8, 1/8) 起的一个格，
 * 帽子层取 (5/8, 1/8) 起的一个格，两格叠起来就是头像。
 *
 * 官方 9 款默认皮肤已随应用打包，第三方与离线账户可直接选用；
 * 微软账户选同一款会真实上传到 Mojang（先弹确认，避免误改正版皮肤）。
 */
@Component
export struct SkinView {
  @StorageLink(K_ACCOUNTS) accounts: Account[] = [];
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();

  @State skinPath: string = '';
  @State imgW: number = 64;
  @State imgH: number = 64;
  @State variant: string = 'classic';
  @State busy: boolean = false;
  @State statusText: string = '';
  @State errorText: string = '';
  @State sizeText: string = '';
  @State activeDefault: string = '';

  aboutToAppear(): void {
    this.loadForAccount();
  }

  private activeAccount(): Account | undefined {
    for (let i = 0; i < this.accounts.length; i++) {
      if (this.accounts[i].id === this.settings.activeAccountId) {
        return this.accounts[i];
      }
    }
    return this.accounts.length > 0 ? this.accounts[0] : undefined;
  }

  private accountKindText(kind: number): string {
    if (kind === ACC_MICROSOFT) {
      return '微软账户';
    }
    if (kind === ACC_THIRD) {
      return '第三方账户';
    }
    return '离线账户';
  }

  /** 读取本地已保存的皮肤，恢复预览 */
  private loadForAccount(): void {
    const acc: Account | undefined = this.activeAccount();
    if (acc === undefined) {
      this.skinPath = '';
      return;
    }
    this.variant = acc.skinModel === 'slim' ? 'slim' : 'classic';
    if (SkinService.hasLocal(acc.id)) {
      const path: string = SkinService.localSkinPath(acc.id);
      try {
        const bytes: Uint8Array = SkinService.readBytes(path);
        const info: SkinInfo = SkinService.inspect(bytes);
        if (info.ok) {
          this.imgW = info.width;
          this.imgH = info.height;
        }
      } catch (e) {
        // 读不到就按 64×64 处理
      }
      this.skinPath = path;
      this.sizeText = this.imgW + ' × ' + this.imgH;
    } else {
      this.skinPath = '';
      this.sizeText = '';
    }
  }

  private setVariant(v: string): void {
    this.variant = v;
    Toast.show(this.getUIContext(), v === 'slim' ? '已切换为纤细模型' : '已切换为经典模型');
  }

  /**
   * 选图 → 校验 → 存本地 → （微软账户）上传。
   * 校验失败时不上传，避免把手机照片当皮肤发到 Mojang。
   */
  private async pickAndApply(): Promise<void> {
    const acc: Account | undefined = this.activeAccount();
    if (acc === undefined) {
      Toast.show(this.getUIContext(), '请先在账户页添加账户');
      return;
    }
    if (this.busy) {
      return;
    }
    this.errorText = '';
    this.statusText = '';
    let uri: string = '';
    try {
      uri = await SkinService.pickImage();
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
      return;
    }
    if (uri.length === 0) {
      return;
    }

    this.busy = true;
    this.statusText = '正在校验图片…';
    try {
      const bytes: Uint8Array = SkinService.readBytes(uri);
      const info: SkinInfo = SkinService.inspect(bytes);
      if (!info.ok) {
        this.errorText = info.error;
        this.statusText = '';
        return;
      }
      this.imgW = info.width;
      this.imgH = info.height;
      this.sizeText = info.width + ' × ' + info.height;
      this.activeDefault = '';

      const saved: string = SkinService.saveLocal(acc.id, bytes);
      this.skinPath = saved;

      if (acc.kind === ACC_MICROSOFT) {
        this.statusText = '正在上传到 Mojang…';
        await SkinService.uploadToMicrosoft(acc, bytes, this.variant);
        this.statusText = '已上传并生效，重新进入游戏即可看到新皮肤';
      } else {
        this.statusText = '已保存到本地预览。' +
          (acc.kind === ACC_THIRD ? '第三方皮肤需上传到皮肤站后台才会在服务器生效。'
            : '离线账户的皮肤由服务端插件决定，本机仅作记录与预览。');
      }
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
      this.statusText = '';
    } finally {
      this.busy = false;
    }
  }

  /** 选用内置官方皮肤；微软账户先确认再上传 */
  private chooseDefault(skin: DefaultSkin): void {
    const acc: Account | undefined = this.activeAccount();
    if (acc === undefined) {
      Toast.show(this.getUIContext(), '请先在账户页添加账户');
      return;
    }
    if (this.busy) {
      return;
    }
    if (acc.kind === ACC_MICROSOFT) {
      this.getUIContext().showAlertDialog({
        title: '上传到 Mojang',
        message: '将把「' + skin.name + '」设为你的正版皮肤（' +
          (skin.variant === 'slim' ? '纤细' : '经典') + '模型），会立即替换当前皮肤。',
        primaryButton: {
          value: '取消',
          action: () => {
          }
        },
        secondaryButton: {
          value: '上传',
          action: () => {
            this.applyDefault(acc, skin);
          }
        }
      });
      return;
    }
    this.applyDefault(acc, skin);
  }

  private async applyDefault(acc: Account, skin: DefaultSkin): Promise<void> {
    this.busy = true;
    this.errorText = '';
    this.statusText = '正在应用「' + skin.name + '」…';
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const bytes: Uint8Array = SkinService.readRaw(ctx, skin.file);
      const info: SkinInfo = SkinService.inspect(bytes);
      if (!info.ok) {
        throw new Error('内置皮肤校验失败：' + info.error);
      }
      this.imgW = info.width;
      this.imgH = info.height;
      this.sizeText = info.width + ' × ' + info.height;
      this.variant = skin.variant;
      this.activeDefault = skin.id;

      const saved: string = SkinService.saveLocal(acc.id, bytes);
      this.skinPath = saved;

      if (acc.kind === ACC_MICROSOFT) {
        await SkinService.uploadToMicrosoft(acc, bytes, skin.variant);
        this.statusText = '已将「' + skin.name + '」上传到 Mojang，进游戏即可看到';
      } else if (acc.kind === ACC_THIRD) {
        this.statusText = '已选用「' + skin.name + '」（本地预览）。' +
          '第三方账户需把同一款皮肤上传到皮肤站后台，服务器里才会显示。';
      } else {
        this.statusText = '已选用「' + skin.name + '」（本地预览）。' +
          '离线账户的皮肤由服务端插件决定，进服后可能看不到。';
      }
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
      this.statusText = '';
    } finally {
      this.busy = false;
    }
  }

  private async resetSkin(): Promise<void> {
    const acc: Account | undefined = this.activeAccount();
    if (acc === undefined || this.busy) {
      return;
    }
    this.errorText = '';
    this.statusText = '';
    this.busy = true;
    try {
      if (acc.kind === ACC_MICROSOFT) {
        await SkinService.resetMicrosoft(acc);
        this.statusText = '已恢复默认皮肤';
      } else {
        this.statusText = '离线 / 第三方账户没有可恢复的在线皮肤';
      }
      this.skinPath = '';
      this.sizeText = '';
      this.activeDefault = '';
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
    } finally {
      this.busy = false;
    }
  }

  /** 头部裁剪预览：两格贴图叠加（本地文件） */
  @Builder
  headPreview(scale: number) {
    Stack() {
      Image(this.skinPath)
        .width(this.imgW * scale)
        .height(this.imgH * scale)
        .interpolation(ImageInterpolation.None)
        .position({ x: -(this.imgW / 8) * scale, y: -(this.imgH / 8) * scale })
      Image(this.skinPath)
        .width(this.imgW * scale)
        .height(this.imgH * scale)
        .interpolation(ImageInterpolation.None)
        .position({ x: -((this.imgW / 8) * 5) * scale, y: -(this.imgH / 8) * scale })
    }
    .width((this.imgW / 8) * scale)
    .height((this.imgH / 8) * scale)
    .clip(true)
    .borderRadius(8)
    .backgroundColor(Theme.accentLight())
  }

  /** 头部裁剪预览：数据源为 rawfile 内置资源 */
  @Builder
  headFromRaw(file: string, scale: number) {
    Stack() {
      Image($rawfile(file))
        .width(64 * scale)
        .height(64 * scale)
        .interpolation(ImageInterpolation.None)
        .position({ x: -8 * scale, y: -8 * scale })
      Image($rawfile(file))
        .width(64 * scale)
        .height(64 * scale)
        .interpolation(ImageInterpolation.None)
        .position({ x: -40 * scale, y: -8 * scale })
    }
    .width(8 * scale)
    .height(8 * scale)
    .clip(true)
    .borderRadius(6)
  }

  @Builder
  variantChip(label: string, key: string) {
    Text(label)
      .fontSize(12)
      .fontColor(this.variant === key ? Theme.onAccent() : $r('app.color.pcl_text_secondary'))
      .backgroundColor(this.variant === key ? Theme.accent() : $r('app.color.pcl_input'))
      .borderRadius(8)
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .onClick(() => {
        this.setVariant(key);
      })
  }

  @Builder
  defaultSkinItem(skin: DefaultSkin) {
    Column() {
      Stack() {
        this.headFromRaw(skin.file, 4)
      }
      .width(36)
      .height(36)

      Text(skin.name)
        .fontSize(9)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.activeDefault === skin.id
          ? Theme.accent() : $r('app.color.pcl_text_primary'))
        .margin({ top: 4 })
      Text(skin.note)
        .fontSize(8)
        .fontColor($r('app.color.pcl_text_hint'))
        .margin({ top: 1 })
    }
    .width(96)
    .padding({ top: 8, bottom: 8 })
    .borderRadius(10)
    .backgroundColor(this.activeDefault === skin.id ? Theme.accentLight() : Color.Transparent)
    .onClick(() => {
      this.chooseDefault(skin);
    })
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Text('皮肤')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.pcl_text_primary'))
          Blank()
          Text('64×64 PNG')
            .fontSize(10)
            .fontColor($r('app.color.pcl_text_hint'))
        }
        .width('100%')

        if (this.activeAccount() === undefined) {
          PclCard() {
            PclEmpty({ text: '还没有账户\n请先在「账户」页登录' })
          }
        } else {
          // 当前账户
          PclCard() {
            Row({ space: 10 }) {
              PclAvatar({ name: this.activeAccount()!.name, avatarSize: 36 })
              Column() {
                Text(this.activeAccount()!.name)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.pcl_text_primary'))
                Row({ space: 6 }) {
                  PclTag({ text: this.accountKindText(this.activeAccount()!.kind), tone: 'muted' })
                  PclTag({ text: this.variant === 'slim' ? '纤细' : '经典', tone: 'primary' })
                }
                .margin({ top: 4 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
          }

          // 预览
          PclCard() {
            Column() {
              PclSectionTitle({ title: '预览', subtitle: this.sizeText.length > 0 ? this.sizeText : '未设置' })
              Row({ space: 16 }) {
                if (this.skinPath.length > 0) {
                  this.headPreview(11)
                  Column() {
                    Text('原始贴图')
                      .fontSize(9)
                      .fontColor($r('app.color.pcl_text_hint'))
                      .width('100%')
                    Image(this.skinPath)
                      .width(72)
                      .height(72)
                      .interpolation(ImageInterpolation.None)
                      .borderRadius(4)
                      .margin({ top: 4 })
                  }
                  .alignItems(HorizontalAlign.Start)
                } else {
                  Column() {
                    PclAvatar({ name: this.activeAccount()!.name, avatarSize: 88 })
                    Text('暂无本地皮肤，选一款内置皮肤或选择图片')
                      .fontSize(9)
                      .fontColor($r('app.color.pcl_text_hint'))
                      .margin({ top: 6 })
                      .width('100%')
                  }
                  .alignItems(HorizontalAlign.Start)
                }
                Blank()
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          // 官方默认皮肤
          PclCard() {
            Column({ space: 8 }) {
              PclSectionTitle({ title: '官方默认皮肤', subtitle: '9 款 · 内置离线可用' })
              Text(this.activeAccount()!.kind === ACC_MICROSOFT
                ? '微软账户选用后会真实上传到 Mojang（会有二次确认），立即替换正版皮肤。'
                : '第三方与离线账户可直接选用：皮肤会保存到本地并在此预览。' +
                  '服务器里能否显示取决于皮肤站或服务端插件。')
                .fontSize(10)
                .lineHeight(16)
                .fontColor($r('app.color.pcl_text_hint'))
                .width('100%')

              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
                ForEach(DefaultSkins.list(), (skin: DefaultSkin) => {
                  this.defaultSkinItem(skin)
                }, (skin: DefaultSkin) => skin.id)
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          // 操作
          PclCard() {
            Column({ space: 10 }) {
              PclSectionTitle({ title: '使用自己的皮肤' })

              Row({ space: 8 }) {
                Text('模型')
                  .fontSize(12)
                  .fontColor($r('app.color.pcl_text_secondary'))
                Blank()
                this.variantChip('经典', 'classic')
                this.variantChip('纤细', 'slim')
              }
              .width('100%')

              PclButton({
                label: this.busy ? '处理中…' : '选择图片并应用',
                kind: 'primary',
                btnHeight: 46,
                disabled: this.busy,
                onTap: () => {
                  this.pickAndApply();
                }
              })

              Button('恢复默认皮肤')
                .type(ButtonType.Normal)
                .width('100%')
                .height(40)
                .borderRadius(10)
                .fontSize(12)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_primary'))
                .enabled(!this.busy)
                .onClick(() => {
                  this.resetSkin();
                })

              if (this.statusText.length > 0) {
                Text(this.statusText)
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor($r('app.color.pcl_text_secondary'))
                  .width('100%')
                  .padding(10)
                  .backgroundColor(Theme.accentLight())
                  .borderRadius(8)
              }
              if (this.errorText.length > 0) {
                Text(this.errorText)
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor($r('app.color.pcl_error'))
                  .width('100%')
                  .padding(10)
                  .backgroundColor('#FDECEC')
                  .borderRadius(8)
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          // 说明
          PclCard() {
            Column({ space: 6 }) {
              PclSectionTitle({ title: '各账户类型的差异' })
              Text('· 微软账户：可上传到 Mojang，进入任意正版服务器都生效\n' +
                '· 第三方账户：需在皮肤站（如 LittleSkin）后台更换，本页仅保存到本地预览\n' +
                '· 离线账户：皮肤取决于服务端插件（如 SkinsRestorer），本机仅作记录')
                .fontSize(10)
                .lineHeight(18)
                .fontColor($r('app.color.pcl_text_secondary'))
                .width('100%')
              Text('上传前会校验 PNG 头部：只接受 64×64、64×32、128×128 的图片，' +
                '其他尺寸或格式会在发出请求前被拦下。')
                .fontSize(10)
                .lineHeight(18)
                .fontColor($r('app.color.pcl_text_hint'))
                .width('100%')
                .margin({ top: 4 })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 1100 })
      .padding({ left: 24, right: 24, top: 4, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }
}
