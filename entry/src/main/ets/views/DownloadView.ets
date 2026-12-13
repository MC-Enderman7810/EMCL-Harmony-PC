import { DownloadTask, TASK_DONE, TASK_FAILED, TASK_RUNNING, Settings, emptySettings } from '../model/Types';
import { K_TASKS, K_SETTINGS } from '../model/Core';
import { PclCard, PclEmpty, PclTag } from '../components/Widgets';
import { Downloads } from '../service/Downloads';
import { Toast } from '../utils/Toast';
import { Theme } from '../utils/Theme';

/**
 * 下载页：展示真实下载任务的进度与结果。
 * 任务由版本页触发，状态写在 AppStorage，这里只负责呈现。
 */
@Component
export struct DownloadView {
  @StorageLink(K_TASKS) tasks: DownloadTask[] = [];
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();

  private stateLabel(state: number): string {
    if (state === TASK_RUNNING) {
      return '进行中';
    }
    if (state === TASK_DONE) {
      return '已完成';
    }
    if (state === TASK_FAILED) {
      return '失败';
    }
    return '等待中';
  }

  private stateTone(state: number): string {
    if (state === TASK_DONE) {
      return 'primary';
    }
    if (state === TASK_FAILED) {
      return 'error';
    }
    if (state === TASK_RUNNING) {
      return 'primary';
    }
    return 'muted';
  }

  private ratio(t: DownloadTask): number {
    if (t.total <= 0) {
      return 0;
    }
    const r: number = t.received / t.total;
    return r > 1 ? 1 : r;
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Text('下载')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.pcl_text_primary'))
          Blank()
          if (this.tasks.length > 0) {
            Text('清理已完成')
              .fontSize(11)
              .fontColor(Theme.accent())
              .onClick(() => {
                Downloads.clearFinished();
                Toast.show(this.getUIContext(), '已清理结束的任务');
              })
          }
        }
        .width('100%')

        if (this.tasks.length === 0) {
          PclCard() {
            Column({ space: 10 }) {
              PclEmpty({ text: '下载队列是空的' })
              Text('在「版本管理 › 在线版本」里点任意版本的「下载」，' +
                '启动器会把版本 JSON 与客户端 jar 写入游戏目录，进度会实时显示在这里。')
                .fontSize(11)
                .lineHeight(18)
                .fontColor($r('app.color.pcl_text_secondary'))
                .width('100%')
            }
            .width('100%')
          }
        } else {
          ForEach(this.tasks, (t: DownloadTask) => {
            PclCard() {
              Column() {
                Row({ space: 8 }) {
                  Text(t.title)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.pcl_text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  PclTag({ text: this.stateLabel(t.state), tone: this.stateTone(t.state) })
                }
                .width('100%')

                if (t.state === TASK_RUNNING) {
                  Progress({
                    value: t.total > 0 ? t.received : 0,
                    total: t.total > 0 ? t.total : 100,
                    type: ProgressType.Linear
                  })
                    .width('100%')
                    .height(4)
                    .color(Theme.accent())
                    .backgroundColor($r('app.color.pcl_divider'))
                    .margin({ top: 8 })
                }

                Text(t.message)
                  .fontSize(10)
                  .lineHeight(15)
                  .fontColor($r('app.color.pcl_text_hint'))
                  .width('100%')
                  .margin({ top: 6 })
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })

                if (t.target.length > 0) {
                  Text(t.target)
                    .fontSize(9)
                    .fontColor($r('app.color.pcl_text_hint'))
                    .width('100%')
                    .margin({ top: 3 })
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }, (t: DownloadTask) => t.id + '_' + t.state)
        }

        PclCard() {
          Column({ space: 6 }) {
            Text('存放位置')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.pcl_text_primary'))
              .width('100%')
            Text(this.settings.gameDir)
              .fontSize(10)
              .lineHeight(15)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
            Text('目录结构遵循官方约定：versions/{版本}/{版本}.json 与 .jar。' +
              '后续版本会补齐 libraries 与 assets 的并行下载。')
              .fontSize(10)
              .lineHeight(15)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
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
