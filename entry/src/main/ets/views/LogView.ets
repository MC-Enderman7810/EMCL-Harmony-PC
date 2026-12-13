import { LogLine } from '../model/Types';
import { Core, K_LOGS, K_RUNTIME_NOTE } from '../model/Core';
import { PclCard, PclTag, PclEmpty } from '../components/Widgets';
import { Clipboard } from '../utils/Clipboard';
import { Toast } from '../utils/Toast';
import { CrashAnalyzer, CrashFinding } from '../service/CrashAnalyzer';
import { NativeJre } from '../service/NativeJre';
import { Theme } from '../utils/Theme';

/**
 * 日志页。
 *
 * 出问题时最烦的是「只看到一句失败，没法把现场发给别人」，
 * 所以这里提供三种复制粒度：全部日志 / 仅错误 / 单行。
 */
@Component
export struct LogView {
  @StorageLink(K_LOGS) logs: LogLine[] = [];
  @StorageLink(K_RUNTIME_NOTE) runtimeNote: string = '';
  /** 崩溃分析结果 */
  @State findings: CrashFinding[] = [];
  @State analyzed: boolean = false;

  private lineText(l: LogLine): string {
    return '[' + l.time + '] [' + l.level + '] ' + l.text;
  }

  private allText(): string {
    const parts: string[] = [];
    parts.push('===== EMCL 运行日志 =====');
    parts.push('共 ' + this.logs.length + ' 条');
    if (this.runtimeNote.length > 0) {
      parts.push('运行时：' + this.runtimeNote);
    }
    parts.push('');
    for (let i = 0; i < this.logs.length; i++) {
      parts.push(this.lineText(this.logs[i]));
    }
    return parts.join('\n');
  }

  private errorsText(): string {
    const parts: string[] = [];
    parts.push('===== EMCL 错误信息 =====');
    let count: number = 0;
    for (let i = 0; i < this.logs.length; i++) {
      if (this.logs[i].level === 'error' || this.logs[i].level === 'warn') {
        parts.push(this.lineText(this.logs[i]));
        count++;
      }
    }
    if (count === 0) {
      parts.push('（暂无错误或警告记录）');
    }
    if (this.runtimeNote.length > 0) {
      parts.push('');
      parts.push('运行时：' + this.runtimeNote);
    }
    return parts.join('\n');
  }

  private async copyAll(): Promise<void> {
    if (this.logs.length === 0) {
      Toast.show(this.getUIContext(), '暂无日志');
      return;
    }
    const ok: boolean = await Clipboard.copy(this.allText());
    Toast.show(this.getUIContext(), ok ? '全部日志已复制' : '复制失败');
  }

  private async copyErrors(): Promise<void> {
    const ok: boolean = await Clipboard.copy(this.errorsText());
    Toast.show(this.getUIContext(), ok ? '错误信息已复制' : '复制失败');
  }

  private async copyOne(l: LogLine): Promise<void> {
    const ok: boolean = await Clipboard.copy(this.lineText(l));
    Toast.show(this.getUIContext(), ok ? '该行已复制' : '复制失败');
  }

  private clear(): void {
    this.getUIContext().showAlertDialog({
      title: '清空日志',
      message: '将清除当前会话的全部日志记录。',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '清空',
        fontColor: '#D64545',
        action: () => {
          Core.put(K_LOGS, [] as LogLine[]);
        }
      }
    });
  }

  private analyze(): void {
    const parts: string[] = [];
    for (let i = 0; i < this.logs.length; i++) {
      parts.push(this.lineText(this.logs[i]));
    }
    const javaLog: string = NativeJre.readLog(65536);
    if (javaLog.length > 0) {
      parts.push(javaLog);
    }
    const text: string = parts.join('\n');
    this.findings = CrashAnalyzer.analyze(text);
    this.analyzed = true;
    if (this.findings.length === 0) {
      Toast.show(this.getUIContext(), CrashAnalyzer.looksLikeCrash(text)
        ? '没匹配到已知崩溃特征，可复制全部发给开发者'
        : '日志看起来正常，没有崩溃迹象');
    }
  }

  private levelTone(level: string): string {
    if (level === 'error') {
      return 'error';
    }
    if (level === 'warn') {
      return 'warn';
    }
    return 'muted';
  }

  private levelColor(level: string): ResourceColor {
    if (level === 'error') {
      return $r('app.color.pcl_error');
    }
    if (level === 'warn') {
      return $r('app.color.pcl_warn');
    }
    return $r('app.color.pcl_text_secondary');
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Text('日志')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.pcl_text_primary'))
          Blank()
          Text(this.logs.length + ' 条')
            .fontSize(10)
            .fontColor($r('app.color.pcl_text_hint'))
        }
        .width('100%')

        PclCard() {
          Column({ space: 8 }) {
            Text('出问题时点这里复制，把内容发给开发者即可定位。')
              .fontSize(10)
              .lineHeight(16)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')

            Row({ space: 8 }) {
              Button('复制错误信息')
                .type(ButtonType.Normal)
                .height(34)
                .borderRadius(9)
                .fontSize(11)
                .backgroundColor(Theme.accent())
                .fontColor(Theme.onAccent())
                .padding({ left: 14, right: 14 })
                .onClick(() => {
                  this.copyErrors();
                })
              Button('复制全部')
                .type(ButtonType.Normal)
                .height(34)
                .borderRadius(9)
                .fontSize(11)
                .backgroundColor(Theme.accentLight())
                .fontColor(Theme.accent())
                .padding({ left: 14, right: 14 })
                .onClick(() => {
                  this.copyAll();
                })
              Blank()
              Button('清空')
                .type(ButtonType.Normal)
                .height(34)
                .borderRadius(9)
                .fontSize(11)
                .backgroundColor($r('app.color.pcl_input'))
                .fontColor($r('app.color.pcl_text_secondary'))
                .padding({ left: 14, right: 14 })
                .onClick(() => {
                  this.clear();
                })
            }
            .width('100%')

            Flex({ wrap: FlexWrap.Wrap }) {
              Button('崩溃分析')
                .type(ButtonType.Normal)
                .height(34)
                .borderRadius(9)
                .fontSize(11)
                .backgroundColor(Theme.accent())
                .fontColor(Theme.onAccent())
                .padding({ left: 14, right: 14 })
                .margin({ right: 8, top: 8, bottom: 8 })
                .onClick(() => {
                  this.analyze();
                })
              if (this.findings.length > 0) {
                Button('收起分析')
                  .type(ButtonType.Normal)
                  .height(34)
                  .borderRadius(9)
                  .fontSize(11)
                  .backgroundColor($r('app.color.pcl_input'))
                  .fontColor($r('app.color.pcl_text_secondary'))
                  .padding({ left: 14, right: 14 })
                  .margin({ right: 8, top: 8, bottom: 8 })
                  .onClick(() => {
                    this.findings = [];
                    this.analyzed = false;
                  })
              }
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        if (this.findings.length > 0) {
          ForEach(this.findings, (f: CrashFinding) => {
            PclCard() {
              Column({ space: 4 }) {
                Row({ space: 6 }) {
                  PclTag({
                    text: f.level === 'error' ? '错误' : '警告',
                    tone: f.level === 'error' ? 'error' : 'warn'
                  })
                  Text(f.title)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.pcl_text_primary'))
                    .layoutWeight(1)
                    .maxLines(2)
                }
                .width('100%')

                Text(f.advice)
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor($r('app.color.pcl_text_secondary'))
                  .width('100%')

                Text(f.evidence)
                  .fontSize(9)
                  .lineHeight(14)
                  .fontColor($r('app.color.pcl_text_hint'))
                  .width('100%')
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }, (f: CrashFinding) => f.title)
        }

        if (this.logs.length === 0) {
          PclCard() {
            PclEmpty({ text: '暂无日志' })
          }
        } else {
          ForEach(this.logs, (l: LogLine, index: number) => {
            Column() {
              Row({ space: 6 }) {
                Text(l.time)
                  .fontSize(9)
                  .fontColor($r('app.color.pcl_text_hint'))
                PclTag({ text: l.level, tone: this.levelTone(l.level) })
                Blank()
                Text('点击复制')
                  .fontSize(8)
                  .fontColor($r('app.color.pcl_text_hint'))
              }
              .width('100%')

              Text(l.text)
                .fontSize(11)
                .lineHeight(17)
                .fontColor(this.levelColor(l.level))
                .width('100%')
                .margin({ top: 3 })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.pcl_card'))
            .borderRadius(10)
            .onClick(() => {
              this.copyOne(l);
            })
          }, (l: LogLine, index: number) => l.time + '_' + index)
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
