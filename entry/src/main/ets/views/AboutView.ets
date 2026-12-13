import { PclCard, PclSectionTitle, PclInfoRow, PclTag } from '../components/Widgets';
import { Theme } from '../utils/Theme';

/**
 * 关于与鸣谢。
 *
 * 这一页同时承担两件事：交代能力边界，和把该致谢的人和项目写清楚。
 */
@Component
export struct AboutView {
  @Builder
  credit(name: string, role: string, detail: string) {
    Row({ space: 10 }) {
      Column() {
        Text(name.substring(0, 1).toUpperCase())
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.onAccent())
      }
      .width(34)
      .height(34)
      .borderRadius(9)
      .backgroundColor(Theme.accent())
      .justifyContent(FlexAlign.Center)

      Column() {
        Row({ space: 6 }) {
          Text(name)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.pcl_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          PclTag({ text: role, tone: role.indexOf('开发者') >= 0 ? 'primary' : 'muted' })
        }
        Text(detail)
          .fontSize(9)
          .lineHeight(14)
          .fontColor($r('app.color.pcl_text_hint'))
          .margin({ top: 3 })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ top: 8, bottom: 8 })
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Text('关于与鸣谢')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.pcl_text_primary'))
          Blank()
          PclTag({ text: 'v1.0.0', tone: 'muted' })
        }
        .width('100%')

        // 应用
        PclCard() {
          Column({ space: 6 }) {
            Text('EMCL')
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.pcl_text_primary'))
              .width('100%')
            Text('EMCL Harmony Launcher')
              .fontSize(11)
              .fontColor(Theme.accent())
              .width('100%')
            Text('面向 HarmonyOS 手机、平板和鸿蒙电脑的原生 Minecraft Java 版启动器，' +
              '界面参考 PCL2 的信息层级与操作路径重做。')
              .fontSize(11)
              .lineHeight(18)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
              .margin({ top: 2 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        // 鸣谢
        PclCard() {
          Column() {
            PclSectionTitle({ title: '鸣谢', subtitle: '按贡献排序' })
            this.credit('DeepSeek Harness', '第一开发者',
              '项目发起、架构设计、ArkTS 实现与全部功能开发')
            Divider().color($r('app.color.pcl_divider'))
            this.credit('MC_Enderman7810', '第二开发者',
              '需求定义、功能验收、HarmonyOS 设备适配与实机测试')
            Divider().color($r('app.color.pcl_divider'))
            this.credit('szy', '第二开发者',
              '参与 EMCL 鸿蒙版功能开发、界面设计与体验优化')
            Divider().color($r('app.color.pcl_divider'))
            this.credit('Modrinth', '数据服务',
              '模组与光影的检索、版本与下载接口，免费开放且无需密钥')
            Divider().color($r('app.color.pcl_divider'))
            this.credit('BMCLAPI', '镜像加速',
              '提供国内可用的版本清单镜像，显著缩短获取时间')
            Divider().color($r('app.color.pcl_divider'))
            this.credit('mcsrvstat.us', '状态查询',
              '服务器在线人数、版本与 MOTD 的实时数据来源')
            Divider().color($r('app.color.pcl_divider'))
            this.credit('authlib-injector', '协议规范',
              '第三方登录（Yggdrasil）遵循其实现约定')
            Divider().color($r('app.color.pcl_divider'))
            this.credit('PCL2', '设计参考',
              '界面信息密度与操作路径的参照对象，Plain Craft Launcher 2')
            Divider().color($r('app.color.pcl_divider'))
            this.credit('Mojang Studios', '游戏与认证',
              'Minecraft Java Edition 本体、账户认证体系，以及官方 9 款默认皮肤的美术资源')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        // 设备适配
        PclCard() {
          Column() {
            PclSectionTitle({ title: '设备适配' })
            PclInfoRow({ label: '手机 / 平板', value: 'Pura 90 · 1320 × 2856 px' })
            PclInfoRow({ label: '鸿蒙电脑', value: '2in1 · 宽屏窗口' })
            PclInfoRow({ label: '宽屏布局', value: '900vp 以上启用 180vp 侧栏' })
            PclInfoRow({ label: '安全区', value: '状态栏与导航条自动避让' })
            Text('所有尺寸使用 vp / fp，不写死像素；手机保持窄栏，电脑自动切换宽栏和双列卡片，' +
              '深色模式与系统字体缩放自动跟随。')
              .fontSize(10)
              .lineHeight(16)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
              .margin({ top: 6 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        // 能力
        PclCard() {
          Column() {
            PclSectionTitle({ title: '能做什么', subtitle: '真实实现' })
            Text('· 微软账户登录：OAuth2 → Xbox Live → XSTS → Minecraft Services → 档案\n' +
              '· 第三方登录：authlib-injector / Yggdrasil，支持 LittleSkin 等皮肤站\n' +
              '· 离线登录：与 Java 端一致的 nameUUIDFromBytes 算法生成 UUID\n' +
              '· 皮肤：解析 PNG 头校验尺寸，微软账户可直接上传到 Mojang\n' +
              '· 版本：Mojang / BMCLAPI 双源清单，版本 JSON 与客户端 jar 落盘\n' +
              '· 模组与光影：按加载器从 Modrinth 检索、安装、启停、删除\n' +
              '· 服务器：内置推荐 + 实时状态查询，支持自定义添加\n' +
              '· 个性化：6 套主题色、深浅色模式，全局即时生效\n' +
              '· 日志：一键复制错误信息（含版本、账户与最近日志）')
              .fontSize(11)
              .lineHeight(19)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        PclCard() {
          Column() {
            PclSectionTitle({ title: '不能做什么', subtitle: '如实说明' })
            Text('鸿蒙原生应用运行在 ArkTS 运行时上，没有 JVM，也无法加载 Android 或 Linux 的 OpenJDK 二进制。' +
              '要在这台手机上真正跑起 Minecraft Java 版，需要一套为 HarmonyOS 编译的 JDK' +
              '（含 AWT、JNI 与图形桥接）以及 OpenGL 转发层，这属于跨平台运行时移植，不在应用层能解决的范围内。')
              .fontSize(11)
              .lineHeight(19)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
            Text('因此「启动游戏」会明确提示缺少运行时，并给出诊断信息与可复制的启动命令，' +
              '不会假装启动成功。启动层已抽象为 JavaRuntime 接口，原生运行时接入后无需改动上层。')
              .fontSize(11)
              .lineHeight(19)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
              .margin({ top: 6 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        // 技术
        PclCard() {
          Column() {
            PclSectionTitle({ title: '技术信息' })
            PclInfoRow({ label: '开发环境', value: 'DevEco Studio 6.1.1.300' })
            PclInfoRow({ label: 'SDK', value: 'HarmonyOS 6.1.1 · API 24' })
            PclInfoRow({ label: '语言 / 框架', value: 'ArkTS + ArkUI（Stage 模型）' })
            PclInfoRow({ label: '包名', value: 'com.emcl.launcher' })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        Text('本应用与 Mojang Studios、Microsoft 无隶属关系。Minecraft 是 Mojang Studios 的商标。' +
          '应用内展示的模组、光影与服务器信息版权归各自作者所有。')
          .fontSize(10)
          .lineHeight(16)
          .fontColor($r('app.color.pcl_text_hint'))
          .width('100%')
          .padding({ left: 4, right: 4 })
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
