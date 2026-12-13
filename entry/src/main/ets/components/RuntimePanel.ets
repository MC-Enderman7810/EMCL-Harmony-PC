import { common } from '@kit.AbilityKit';
import { Settings, emptySettings } from '../model/Types';
import { Core, K_RUNTIME, K_RUNTIME_NOTE, K_SETTINGS } from '../model/Core';
import { PclCard, PclSectionTitle, PclTag, PclInfoRow } from '../components/Widgets';
import { NativeJre, JvmLoadResult, JvmStatus, JvmStartResult } from '../service/NativeJre';
import { JvmOptions } from '../service/JvmOptions';
import { JreRegistry, JavaRuntimeEntry } from '../service/JreRegistry';
import { VersionLoader } from '../service/VersionLoader';
import { Clipboard } from '../utils/Clipboard';
import { Toast } from '../utils/Toast';
import { Theme } from '../utils/Theme';

/**
 * Java 运行时面板（多运行时版）。
 *
 * 可以放多份 JRE 在 files/java/<名字>/ 下，启动时按「用户指定 →
 * 版本所需主版本 → 任意可用」自动挑选；也可以在这里手动指定。
 */
@Component
export struct RuntimePanel {
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();

  @State runtimes: JavaRuntimeEntry[] = [];
  @State required: number = 0;
  @State busy: boolean = false;
  @State message: string = '';
  @State messageError: boolean = false;

  // 进程内 JVM 自检状态
  @State vmState: string = 'idle';
  @State vmHeadline: string = '';
  @State vmOutput: string = '';
  @State vmFailed: boolean = false;
  private vmTimer: number = -1;

  aboutToAppear(): void {
    this.refresh();
  }

  aboutToDisappear(): void {
    if (this.vmTimer >= 0) {
      clearTimeout(this.vmTimer);
      this.vmTimer = -1;
    }
  }

  /** 重新扫描，并把状态同步给主页与顶栏 */
  private refresh(): void {
    this.runtimes = JreRegistry.scan();
    this.required = 0;
    const vid: string = this.settings.activeVersionId;
    if (vid !== undefined && vid !== null && vid.length > 0) {
      const r = VersionLoader.resolve(this.settings.gameDir + '/versions', vid);
      if (r !== undefined) {
        this.required = r.javaMajor;
      }
    }
    const pick: JavaRuntimeEntry | undefined = JreRegistry.resolve(this.settings, this.required);
    Core.put(K_RUNTIME, pick !== undefined);
    Core.put(K_RUNTIME_NOTE, pick !== undefined
      ? '已选用 Java ' + pick.major + '（' + pick.name + '）'
      : (this.runtimes.length > 0 ? '运行时不可用' : '未检测到 JRE'));
  }

  private selectedDir(): string {
    const pick: JavaRuntimeEntry | undefined = JreRegistry.resolve(this.settings, this.required);
    return pick !== undefined ? pick.dir : '';
  }

  private async select(entry: JavaRuntimeEntry): Promise<void> {
    await Core.patchSettings((s: Settings) => {
      s.javaPath = entry.dir;
    });
    this.refresh();
    Toast.show(this.getUIContext(), '已选用 ' + entry.name);
  }

  /** 安装新运行时到 files/java/jre-<时间戳> */
  private async install(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.message = '';
    this.messageError = false;
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const target: string = JreRegistry.installTarget('jre-' + Date.now());
      const root: string = await NativeJre.installFromZip(ctx, target);
      this.refresh();
      if (root.length === 0) {
        this.message = '已取消安装';
      } else {
        const p = NativeJre.probeAt(root);
        this.message = p.found
          ? '安装完成，已识别 Java ' + JreRegistry.majorOf(p.version) + '（' + p.version + '）'
          : '已解压到 ' + root + '，但未通过校验：' + p.error;
        this.messageError = !p.found;
      }
    } catch (e) {
      const err: Error = e as Error;
      this.message = err.message;
      this.messageError = true;
    } finally {
      this.busy = false;
    }
  }

  private testLoad(): void {
    const dir: string = this.selectedDir();
    if (dir.length === 0) {
      this.message = '没有可用于测试的运行时';
      this.messageError = true;
      return;
    }
    const r: JvmLoadResult = NativeJre.tryLoadJvm(dir);
    if (r.ok) {
      this.message = '进程内加载成功：已解析 ' + r.symbol + '，该运行时具备在本机进程内启动 JVM 的能力。';
      this.messageError = false;
    } else {
      this.message = '进程内加载失败：' + r.error;
      this.messageError = true;
    }
  }

  /**
   * JVM 自检：真的创建一台虚拟机并执行 MjhlProbe。
   * 这是「能不能在本机跑 Java」的最终判据——不是探测，是实跑。
   */
  private selfTest(): void {
    const dir: string = this.selectedDir();
    if (dir.length === 0) {
      this.vmState = 'failed';
      this.vmFailed = true;
      this.vmHeadline = '没有可用的运行时，先安装一份 JRE';
      this.vmOutput = '';
      return;
    }
    if (this.vmState === 'creating' || this.vmState === 'running') {
      Toast.show(this.getUIContext(), 'JVM 还在运行');
      return;
    }
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const args: string[] = JvmOptions.build(this.settings);
    const r: JvmStartResult = NativeJre.selfTest(ctx, dir, args);
    this.vmFailed = false;
    this.vmOutput = '';
    this.vmHeadline = r.message;
    if (!r.ok) {
      this.vmFailed = true;
      this.vmState = 'failed';
      return;
    }
    this.vmState = 'creating';
    this.vmHeadline = '正在创建 JVM…';
    this.schedulePoll(0);
  }

  /** 轮询原生状态：setTimeout 链，避免 setInterval 堆积请求 */
  private schedulePoll(delay: number): void {
    if (this.vmTimer >= 0) {
      clearTimeout(this.vmTimer);
    }
    this.vmTimer = setTimeout(() => {
      this.vmTimer = -1;
      this.pollOnce();
    }, delay);
  }

  private pollOnce(): void {
    const st: JvmStatus = NativeJre.pollVm();
    this.vmState = st.state;
    if (st.state === 'creating') {
      this.vmHeadline = '正在创建 JVM…';
      this.schedulePoll(250);
      return;
    }
    if (st.state === 'running') {
      this.vmHeadline = 'JVM 已就绪，正在执行自检类…';
      this.schedulePoll(250);
      return;
    }
    if (st.state === 'done') {
      this.vmFailed = !st.mainRan;
      const lines: string[] = [];
      lines.push('Java ' + st.version + '  ·  ' + st.vmName);
      lines.push('os.arch=' + st.osArch + '  ·  耗时 ' + st.costMs + ' ms');
      lines.push(st.mainRan ? '自检类 main() 执行成功' : ('自检类执行失败：' + st.mainError));
      this.vmHeadline = lines.join('\n');
      this.vmOutput = st.output;
      return;
    }
    if (st.state === 'failed') {
      this.vmFailed = true;
      this.vmHeadline = 'JVM 创建失败：' + st.error;
      this.vmOutput = st.output;
      return;
    }
    this.vmState = 'idle';
  }

  private stopVm(): void {
    const ok: boolean = NativeJre.stopVm();
    Toast.show(this.getUIContext(), ok ? '已请求停止 JVM' : '没有可停止的 JVM');
    this.schedulePoll(400);
  }

  private async copyDiag(): Promise<void> {
    const parts: string[] = [];
    parts.push('===== EMCL 运行时诊断 =====');
    parts.push('多运行时目录: ' + JreRegistry.root());
    parts.push('兼容目录: ' + NativeJre.dir());
    parts.push('版本所需 Java: ' + (this.required > 0 ? '' + this.required : '未声明'));
    parts.push('已选目录: ' + (this.selectedDir().length > 0 ? this.selectedDir() : '无'));
    for (let i = 0; i < this.runtimes.length; i++) {
      const e: JavaRuntimeEntry = this.runtimes[i];
      parts.push('· ' + e.name + ' | available=' + e.available + ' major=' + e.major +
        ' version=' + e.version + ' arch=' + e.arch +
        (e.error.length > 0 ? ' error=' + e.error : ''));
    }
    if (this.runtimes.length === 0) {
      parts.push('（未发现任何运行时目录）');
    }
    const log: string = NativeJre.readLog(4096);
    if (log.length > 0) {
      parts.push('--- java 日志尾部 ---');
      parts.push(log);
    }
    const ok: boolean = await Clipboard.copy(parts.join('\n'));
    Toast.show(this.getUIContext(), ok ? '诊断信息已复制' : '复制失败');
  }

  @Builder
  actionButton(label: string, primary: boolean, action: () => void) {
    Button(label)
      .type(ButtonType.Normal)
      .height(34)
      .borderRadius(9)
      .fontSize(11)
      .backgroundColor(primary ? Theme.accent() : $r('app.color.pcl_input'))
      .fontColor(primary ? Theme.onAccent() : $r('app.color.pcl_text_primary'))
      .padding({ left: 14, right: 14 })
      .margin({ right: 8, bottom: 8 })
      .enabled(!this.busy)
      .onClick(() => {
        action();
      })
  }

  @Builder
  runtimeRow(e: JavaRuntimeEntry) {
    Row({ space: 8 }) {
      Column() {
        Row({ space: 6 }) {
          Text(e.name)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.pcl_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          PclTag({
            text: e.available ? ('Java ' + e.major) : '不可用',
            tone: e.available ? 'primary' : 'error'
          })
          if (this.selectedDir() === e.dir) {
            PclTag({ text: '当前', tone: 'warn' })
          }
        }
        Text(e.available
          ? (e.version + ' · ' + e.arch)
          : e.error)
          .fontSize(9)
          .lineHeight(14)
          .fontColor($r('app.color.pcl_text_hint'))
          .margin({ top: 2 })
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (e.available && this.selectedDir() !== e.dir) {
        Text('选用')
          .fontSize(11)
          .fontColor(Theme.accent())
          .padding({ left: 8, right: 4, top: 4, bottom: 4 })
          .onClick(() => {
            this.select(e);
          })
      }
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .border({ width: { bottom: 1 }, color: $r('app.color.pcl_divider') })
  }

  build() {
    PclCard() {
      Column({ space: 8 }) {
        PclSectionTitle({
          title: 'Java 运行时',
          subtitle: this.runtimes.length > 0 ? this.runtimes.length + ' 个' : '未安装'
        })

        PclInfoRow({
          label: '当前版本需要',
          value: this.required > 0 ? 'Java ' + this.required : '未声明'
        })

        if (this.runtimes.length === 0) {
          Text('尚未放置任何 Java 运行时。应用不附带 JRE，需要一份为 HarmonyOS 编译的版本。')
            .fontSize(10)
            .lineHeight(16)
            .fontColor($r('app.color.pcl_text_hint'))
            .width('100%')
        } else {
          ForEach(this.runtimes, (e: JavaRuntimeEntry) => {
            this.runtimeRow(e)
          }, (e: JavaRuntimeEntry) => e.dir)
        }

        Text('目录：' + JreRegistry.root())
          .fontSize(9)
          .fontColor($r('app.color.pcl_text_hint'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Flex({ wrap: FlexWrap.Wrap }) {
          this.actionButton(this.busy ? '安装中…' : '安装 JRE 包', true, () => {
            this.install();
          })
          this.actionButton('重新检测', false, () => {
            this.refresh();
            Toast.show(this.getUIContext(), '已重新检测');
          })
          this.actionButton('测试加载', false, () => {
            this.testLoad();
          })
          this.actionButton(this.vmState === 'creating' || this.vmState === 'running'
            ? 'JVM 运行中…' : '启动 JVM 自检', false, () => {
            this.selfTest();
          })
          if (this.vmState === 'creating' || this.vmState === 'running') {
            this.actionButton('停止 JVM', false, () => {
              this.stopVm();
            })
          }
          this.actionButton('复制诊断', false, () => {
            this.copyDiag();
          })
        }
        .width('100%')

        if (this.vmHeadline.length > 0) {
          Column({ space: 4 }) {
            Text(this.vmHeadline)
              .fontSize(10)
              .lineHeight(16)
              .fontColor(this.vmFailed ? $r('app.color.pcl_error') : $r('app.color.pcl_text_primary'))
              .width('100%')
            if (this.vmOutput.length > 0) {
              Text(this.vmOutput)
                .fontSize(9)
                .lineHeight(14)
                .fontColor($r('app.color.pcl_text_secondary'))
                .width('100%')
                .maxLines(16)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .width('100%')
          .padding(9)
          .backgroundColor(this.vmFailed ? '#FDECEC' : Theme.accentLight())
          .borderRadius(8)
          .alignItems(HorizontalAlign.Start)
        }

        if (this.message.length > 0) {
          Text(this.message)
            .fontSize(10)
            .lineHeight(16)
            .fontColor(this.messageError ? $r('app.color.pcl_error') : $r('app.color.pcl_text_secondary'))
            .width('100%')
            .padding(9)
            .backgroundColor(this.messageError ? '#FDECEC' : Theme.accentLight())
            .borderRadius(8)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }
}
