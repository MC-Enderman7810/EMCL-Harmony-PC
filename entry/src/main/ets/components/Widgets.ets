import { Theme } from '../utils/Theme';
/**
 * 通用组件，视觉语言参照 PCL2。
 * 强调色走 Theme（运行时可换），其余颜色走资源（$r），深色模式自动生效。
 */

/** 白色圆角卡片容器 */
@Component
export struct PclCard {
  @BuilderParam content: () => void = this.empty;

  @Builder
  empty() {
  }

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor($r('app.color.pcl_card'))
    .borderRadius(14)
  }
}

/** 按钮，kind: primary / ghost / danger */
@Component
export struct PclButton {
  @Prop label: string = '';
  @Prop kind: string = 'primary';
  @Prop disabled: boolean = false;
  @Prop btnHeight: number = 48;
  onTap: () => void = () => {
  };

  private bgColor(): ResourceColor {
    if (this.kind === 'primary') {
      return Theme.accent();
    }
    if (this.kind === 'danger') {
      return $r('app.color.pcl_error');
    }
    return $r('app.color.pcl_input');
  }

  private fgColor(): ResourceColor {
    if (this.kind === 'primary') {
      return Theme.onAccent();
    }
    if (this.kind === 'danger') {
      return '#FFFFFF';
    }
    return $r('app.color.pcl_text_primary');
  }

  build() {
    Button(this.label)
      .type(ButtonType.Normal)
      .width('100%')
      .height(this.btnHeight)
      .borderRadius(12)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .backgroundColor(this.bgColor())
      .fontColor(this.fgColor())
      .enabled(!this.disabled)
      .opacity(this.disabled ? 0.45 : 1)
      .onClick(() => {
        if (!this.disabled) {
          this.onTap();
        }
      })
  }
}

/** 小标签 */
@Component
export struct PclTag {
  @Prop text: string = '';
  @Prop tone: string = 'primary';

  private bg(): ResourceColor {
    if (this.tone === 'warn') {
      return '#FFF6E0';
    }
    if (this.tone === 'error') {
      return '#FDECEC';
    }
    if (this.tone === 'muted') {
      return $r('app.color.pcl_input');
    }
    return Theme.accentLight();
  }

  private fg(): ResourceColor {
    if (this.tone === 'warn') {
      return '#9A6B00';
    }
    if (this.tone === 'error') {
      return $r('app.color.pcl_error');
    }
    if (this.tone === 'muted') {
      return $r('app.color.pcl_text_secondary');
    }
    return Theme.accent();
  }

  build() {
    Text(this.text)
      .fontSize(11)
      .fontColor(this.fg())
      .backgroundColor(this.bg())
      .borderRadius(6)
      .padding({ left: 7, right: 7, top: 3, bottom: 3 })
  }
}

/** 圆形头像：用账户名首字 + 由名字决定的配色，避免依赖网络头像 */
@Component
export struct PclAvatar {
  @Prop name: string = '';
  @Prop avatarSize: number = 40;

  private palette: string[] = ['#16A34A', '#2F7FD1', '#B4703A', '#8A5CD1', '#C7546E', '#2E9E8F'];

  private color(): string {
    let sum: number = 0;
    for (let i = 0; i < this.name.length; i++) {
      sum += this.name.charCodeAt(i);
    }
    return this.palette[sum % this.palette.length];
  }

  private initial(): string {
    if (this.name.length === 0) {
      return '?';
    }
    return this.name.substring(0, 1).toUpperCase();
  }

  build() {
    Stack() {
      Text(this.initial())
        .fontSize(this.avatarSize * 0.4)
        .fontColor('#FFFFFF')
        .fontWeight(FontWeight.Bold)
    }
    .width(this.avatarSize)
    .height(this.avatarSize)
    .borderRadius(this.avatarSize / 2)
    .backgroundColor(this.color())
  }
}

/** 键值信息行 */
@Component
export struct PclInfoRow {
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop valueColor: string = '';

  build() {
    Row() {
      Text(this.label)
        .fontSize(13)
        .fontColor($r('app.color.pcl_text_secondary'))
      Blank()
      Text(this.value)
        .fontSize(13)
        .fontColor(this.valueColor.length > 0 ? this.valueColor : $r('app.color.pcl_text_primary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ top: 7, bottom: 7 })
  }
}

/** 分区标题 */
@Component
export struct PclSectionTitle {
  @Prop title: string = '';
  @Prop subtitle: string = '';

  build() {
    Row() {
      Text(this.title)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.pcl_text_primary'))
      Blank()
      if (this.subtitle.length > 0) {
        Text(this.subtitle)
          .fontSize(11)
          .fontColor($r('app.color.pcl_text_hint'))
      }
    }
    .width('100%')
    .margin({ bottom: 8 })
  }
}

/** 空状态占位 */
@Component
export struct PclEmpty {
  @Prop text: string = '暂无内容';

  build() {
    Column() {
      Text(this.text)
        .fontSize(13)
        .fontColor($r('app.color.pcl_text_hint'))
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .padding({ top: 28, bottom: 28 })
    .alignItems(HorizontalAlign.Center)
  }
}

/** 输入框：统一样式 */
@Component
export struct PclInput {
  @Prop placeholder: string = '';
  @Prop text: string = '';
  @Prop isPassword: boolean = false;
  onTextChange: (v: string) => void = () => {
  };

  build() {
    TextInput({ text: this.text, placeholder: this.placeholder })
      .type(this.isPassword ? InputType.Password : InputType.Normal)
      .width('100%')
      .height(46)
      .borderRadius(10)
      .backgroundColor($r('app.color.pcl_input'))
      .fontSize(14)
      .fontColor($r('app.color.pcl_text_primary'))
      .placeholderColor($r('app.color.pcl_text_hint'))
      .padding({ left: 12, right: 12 })
      .onChange((v: string) => {
        this.onTextChange(v);
      })
  }
}
