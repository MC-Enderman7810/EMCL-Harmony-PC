import { Settings, InstalledVersion, emptySettings } from '../model/Types';
import { ContentFile, ModHit, KIND_MOD, KIND_SHADER } from '../model/ContentTypes';
import { K_SETTINGS, K_INSTALLED } from '../model/Core';
import { PclCard, PclButton, PclTag, PclAvatar, PclEmpty, PclInput } from '../components/Widgets';
import { ContentManager } from '../service/ContentManager';
import { Modrinth } from '../service/Modrinth';
import { Downloads } from '../service/Downloads';
import { MinecraftService } from '../service/MinecraftService';
import { Toast } from '../utils/Toast';
import { Theme } from '../utils/Theme';
import { ModMetaReader, ModMeta } from '../service/ModMeta';
import { GameData, SaveEntry, PackEntry } from '../service/GameData';
import { GameDirs } from '../model/GameDirs';

interface MetaEntry {
  path: string;
  meta: ModMeta;
}

/** 资源页的四个页签：两个可联网获取，两个是本地文件管理 */
const KIND_SAVE: string = 'save';
const KIND_PACK: string = 'pack';

/**
 * 资源页：模组与光影共用同一套界面逻辑。
 *
 * 两个页签的区别只有三处：目录（mods / shaderpacks）、文件后缀（.jar / .zip）、
 * 以及在线检索时是否按游戏版本与加载器过滤。
 */
@Component
export struct ResourceView {
  @StorageLink(K_SETTINGS) settings: Settings = emptySettings();
  @StorageLink(K_INSTALLED) installed: InstalledVersion[] = [];

  @State kind: string = KIND_MOD;
  @State files: ContentFile[] = [];
  @State query: string = '';
  @State searching: boolean = false;
  @State installing: string = '';
  @State hits: ModHit[] = [];
  @State searchOffset: number = 0;
  @State loadingMore: boolean = false;
  @State isWide: boolean = false;
  @State errorText: string = '';
  @State showOnline: boolean = false;
  /** 模组 jar 内解析出的元数据，按路径索引 */
  @State metas: MetaEntry[] = [];
  /** 存档与资源包 */
  @State saves: SaveEntry[] = [];
  @State packs: PackEntry[] = [];

  aboutToAppear(): void {
    this.refresh();
    // PCL2 风格：进入资源页就直接展示推荐模组，不需要先输入关键词。
    if (this.kind === KIND_MOD || this.kind === KIND_SHADER) {
      this.showOnline = true;
      this.doSearch();
    }
  }

  /**
   * 模组 / 光影 / 存档 / 资源包所属目录。
   * 开启版本隔离后落在 versions/{当前版本} 下，否则与游戏目录相同。
   */
  private contentDir(): string {
    return GameDirs.instance(this.settings, this.settings.activeVersionId);
  }

  private refresh(): void {
    if (this.kind === KIND_SAVE) {
      this.files = [];
      this.metas = [];
      this.saves = GameData.listSaves(this.contentDir());
      return;
    }
    if (this.kind === KIND_PACK) {
      this.files = [];
      this.metas = [];
      this.packs = GameData.listResourcePacks(this.contentDir());
      return;
    }
    this.files = ContentManager.list(this.kind, this.contentDir());
    this.metas = [];
    this.loadMetas().catch((e: Error) => {
      this.errorText = '读取模组信息失败：' + e.message;
    });
  }

  /** 逐个解包 jar 读取清单，失败的不影响其它项 */
  private async loadMetas(): Promise<void> {
    if (this.kind !== KIND_MOD) {
      this.metas = [];
      return;
    }
    const list: ContentFile[] = this.files;
    const out: MetaEntry[] = [];
    for (let i = 0; i < list.length; i++) {
      const lower: string = list[i].filename.toLowerCase();
      if (!lower.endsWith('.jar') && !lower.endsWith('.jar.disabled')) {
        continue;
      }
      const meta: ModMeta = await ModMetaReader.inspect(list[i].path);
      const entry: MetaEntry = { path: list[i].path, meta: meta };
      out.push(entry);
    }
    this.metas = out;
  }

  private metaOf(path: string): ModMeta | undefined {
    for (let i = 0; i < this.metas.length; i++) {
      if (this.metas[i].path === path) {
        return this.metas[i].meta;
      }
    }
    return undefined;
  }

  private installedModIds(): string[] {
    const out: string[] = [];
    for (let i = 0; i < this.metas.length; i++) {
      if (this.metas[i].meta.ok && this.metas[i].meta.id.length > 0) {
        out.push(this.metas[i].meta.id);
      }
    }
    return out;
  }

  /** 依赖里声明了、但本地没装的前置模组 */
  private missingDeps(meta: ModMeta): string[] {
    const ids: string[] = this.installedModIds();
    const out: string[] = [];
    for (let i = 0; i < meta.depends.length; i++) {
      let found: boolean = false;
      for (let j = 0; j < ids.length; j++) {
        if (ids[j] === meta.depends[i]) {
          found = true;
          break;
        }
      }
      if (!found) {
        out.push(meta.depends[i]);
      }
    }
    return out;
  }

  private switchKind(kind: string): void {
    if (this.kind === kind) {
      return;
    }
    this.kind = kind;
    this.hits = [];
    this.errorText = '';
    this.showOnline = kind === KIND_MOD || kind === KIND_SHADER;
    this.refresh();
    if (this.showOnline) {
      this.doSearch();
    }
  }

  private isDigit(c: string): boolean {
    return c >= '0' && c <= '9';
  }

  /**
   * 从版本 id 里取出 Minecraft 版本号。
   * 版本目录名可能是 "1.21.1"、也可能带加载器前缀 "fabric-loader-0.15.11-1.21.1"，
   * 这里取第一个形如 1.x[.x] 的片段，正好避开加载器版本号。
   */
  private gameVersion(): string {
    let id: string = this.settings.activeVersionId;
    if (id.length === 0 && this.installed.length > 0) {
      id = this.installed[0].id;
    }
    for (let i = 0; i < id.length; i++) {
      if (id.charAt(i) !== '1' || i + 1 >= id.length || id.charAt(i + 1) !== '.') {
        continue;
      }
      if (i > 0 && this.isDigit(id.charAt(i - 1))) {
        continue;
      }
      let s: string = '';
      for (let j = i; j < id.length; j++) {
        const c: string = id.charAt(j);
        if (this.isDigit(c)) {
          s += c;
        } else if (c === '.' && s.length > 0 && !s.endsWith('.')) {
          s += c;
        } else {
          break;
        }
      }
      if (s.endsWith('.')) {
        s = s.substring(0, s.length - 1);
      }
      if (s.length >= 3) {
        return s;
      }
    }
    return '';
  }

  /** 当前版本的加载器，用于 Modrinth 的 categories 过滤 */
  private loaderId(): string {
    let id: string = this.settings.activeVersionId;
    if (id.length === 0 && this.installed.length > 0) {
      id = this.installed[0].id;
    }
    const name: string = MinecraftService.detectLoader(id);
    if (name === 'Fabric') {
      return 'fabric';
    }
    if (name === 'Forge') {
      return 'forge';
    }
    if (name === 'NeoForge') {
      return 'neoforge';
    }
    if (name === 'Quilt') {
      return 'quilt';
    }
    return '';
  }

  private targetText(): string {
    const v: string = this.gameVersion();
    const l: string = this.loaderId();
    if (v.length === 0) {
      return '未检测到版本';
    }
    return v + (l.length > 0 ? ' · ' + l : ' · 原版');
  }

  private async doSearch(): Promise<void> {
    if (this.searching) {
      return;
    }
    this.searching = true;
    this.errorText = '';
    this.showOnline = true;
    this.searchOffset = 0;
    try {
      this.hits = await Modrinth.search(this.kind, this.query, this.gameVersion(), this.loaderId());
      this.searchOffset = this.hits.length;
      if (this.hits.length === 0) {
        this.errorText = '没有匹配的结果，换个关键词或检查版本/加载器过滤';
      }
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
    } finally {
      this.searching = false;
    }
  }

  /** PCL2 风格的推荐流：继续向后翻页，不限制用户只能看固定数量。 */
  private async loadMore(): Promise<void> {
    if (this.loadingMore || this.searching) {
      return;
    }
    this.loadingMore = true;
    try {
      const more: ModHit[] = await Modrinth.search(this.kind, this.query, this.gameVersion(), this.loaderId(), this.searchOffset);
      if (more.length === 0) {
        this.errorText = '没有更多推荐了';
      } else {
        this.hits = this.hits.concat(more);
        this.searchOffset += more.length;
      }
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
    } finally {
      this.loadingMore = false;
    }
  }

  private async install(hit: ModHit): Promise<void> {
    if (this.installing.length > 0) {
      return;
    }
    this.installing = hit.project_id;
    this.errorText = '';
    try {
      const isMod: boolean = this.kind === KIND_MOD;
      const gv: string = this.gameVersion();
      const ld: string = this.loaderId();
      let vers = await Modrinth.versions(hit.project_id, isMod ? gv : '', isMod ? ld : '');
      if (vers.length === 0) {
        // 带过滤找不到时退回全量，避免用户完全无从下手
        vers = await Modrinth.versions(hit.project_id, '', '');
      }
      if (vers.length === 0) {
        throw new Error('该项目没有可下载的文件');
      }
      const f = Modrinth.pickFile(vers[0]);
      if (f === undefined) {
        throw new Error('该项目没有可下载的文件');
      }
      if (!Modrinth.isTrusted(f.url)) {
        throw new Error('下载地址不在可信范围内，已拒绝');
      }
      const target: string = ContentManager.prepareTarget(this.kind, this.contentDir(), f.filename);
      await Downloads.downloadToFile(f.url, target);
      this.refresh();
      Toast.show(this.getUIContext(), hit.title + ' 已安装');
    } catch (e) {
      const err: Error = e as Error;
      this.errorText = err.message;
    } finally {
      this.installing = '';
    }
  }

  private toggle(item: ContentFile): void {
    const enabled: boolean = ContentManager.toggle(item, this.kind);
    this.refresh();
    Toast.show(this.getUIContext(), item.name + (enabled ? ' 已启用' : ' 已禁用'));
  }

  private confirmRemove(item: ContentFile): void {
    this.getUIContext().showAlertDialog({
      title: '删除文件',
      message: '将从磁盘删除「' + item.filename + '」，不可恢复。',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#D64545',
        action: () => {
          const ok: boolean = ContentManager.remove(item);
          this.refresh();
          Toast.show(this.getUIContext(), ok ? '已删除' : '删除失败');
        }
      }
    });
  }

  private sizeText(bytes: number): string {
    if (bytes >= 1024 * 1024) {
      return (bytes / 1024 / 1024).toFixed(1) + ' MB';
    }
    return Math.max(1, Math.round(bytes / 1024)) + ' KB';
  }

  private confirmDelete(path: string, name: string): void {
    this.getUIContext().showAlertDialog({
      title: '删除',
      message: '将从磁盘删除「' + name + '」，不可恢复。',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#D64545',
        action: () => {
          const ok: boolean = GameData.deletePath(path);
          this.refresh();
          Toast.show(this.getUIContext(), ok ? '已删除' : '删除失败');
        }
      }
    });
  }

  @Builder
  dataCard() {
    PclCard() {
      Column() {
        Row() {
          Text(this.kind === KIND_SAVE ? '存档' : '资源包')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.pcl_text_primary'))
          Blank()
          Text((this.kind === KIND_SAVE ? this.saves.length : this.packs.length) + ' 个')
            .fontSize(10)
            .fontColor($r('app.color.pcl_text_hint'))
        }
        .width('100%')
        .margin({ bottom: 4 })

        if (this.kind === KIND_SAVE && this.saves.length === 0) {
          PclEmpty({ text: 'saves 目录为空\n进入游戏新建世界后会出现在这里' })
        }
        if (this.kind === KIND_PACK && this.packs.length === 0) {
          PclEmpty({ text: 'resourcepacks 目录为空\n放入 zip 或解包后的目录即可' })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }

    if (this.kind === KIND_SAVE) {
      ForEach(this.saves, (s: SaveEntry) => {
        PclCard() {
          Column() {
            Text(s.name)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.pcl_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(s.sizeMb + ' MB · ' + s.modified)
              .fontSize(9)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
              .margin({ top: 3 })
            Row() {
              Blank()
              Button('删除')
                .type(ButtonType.Normal)
                .height(30)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor('#FDECEC')
                .fontColor($r('app.color.pcl_error'))
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  this.confirmDelete(s.path, s.name);
                })
            }
            .width('100%')
            .margin({ top: 8 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }, (s: SaveEntry) => s.path)
    }

    if (this.kind === KIND_PACK) {
      ForEach(this.packs, (p: PackEntry) => {
        PclCard() {
          Column() {
            Row({ space: 8 }) {
              Text(p.name)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.pcl_text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              PclTag({ text: p.isDir ? '目录' : 'zip', tone: 'muted' })
            }
            .width('100%')
            Text(p.sizeMb + ' MB')
              .fontSize(9)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
              .margin({ top: 3 })
            Row() {
              Blank()
              Button('删除')
                .type(ButtonType.Normal)
                .height(30)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor('#FDECEC')
                .fontColor($r('app.color.pcl_error'))
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  this.confirmDelete(p.path, p.name);
                })
            }
            .width('100%')
            .margin({ top: 8 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }, (p: PackEntry) => p.path)
    }
  }

  @Builder
  kindTab(label: string, kind: string) {
    Text(label)
      .fontSize(13)
      .fontColor(this.kind === kind ? Theme.onAccent() : $r('app.color.pcl_text_secondary'))
      .backgroundColor(this.kind === kind ? Theme.accent() : Color.Transparent)
      .borderRadius(8)
      .padding({ left: 16, right: 16, top: 7, bottom: 7 })
      .onClick(() => {
        this.switchKind(kind);
      })
  }

  @Builder
  installedCard() {
    PclCard() {
      Column() {
        Row() {
          Text(this.kind === KIND_MOD ? '已安装模组' : '已安装光影')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.pcl_text_primary'))
          Blank()
          Text(this.files.length + ' 个')
            .fontSize(10)
            .fontColor($r('app.color.pcl_text_hint'))
        }
        .width('100%')
        .margin({ bottom: 4 })

        if (this.files.length === 0) {
          PclEmpty({
            text: this.kind === KIND_MOD
              ? 'mods 目录为空\n可以在下面搜索并一键安装'
              : 'shaderpacks 目录为空\n光影需要 Iris 或 OptiFine 支持'
          })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }

    ForEach(this.files, (item: ContentFile) => {
      PclCard() {
        Column() {
          Row({ space: 8 }) {
            Text(item.name)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.pcl_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            PclTag({ text: item.enabled ? '启用' : '禁用', tone: item.enabled ? 'primary' : 'muted' })
          }
          .width('100%')

          Text(this.sizeText(item.size) + ' · ' + item.filename)
            .fontSize(9)
            .fontColor($r('app.color.pcl_text_hint'))
            .width('100%')
            .margin({ top: 3 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (this.metaOf(item.path) !== undefined && this.metaOf(item.path)!.ok) {
            Text(this.metaOf(item.path)!.name + ' · v' + this.metaOf(item.path)!.version +
              ' · ' + this.metaOf(item.path)!.loader)
              .fontSize(10)
              .fontColor(Theme.accent())
              .width('100%')
              .margin({ top: 3 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }

          if (this.metaOf(item.path) !== undefined && this.metaOf(item.path)!.ok &&
            this.missingDeps(this.metaOf(item.path)!).length > 0) {
            Text('缺少前置：' + this.missingDeps(this.metaOf(item.path)!).join('、'))
              .fontSize(9)
              .lineHeight(14)
              .fontColor('#E0A21A')
              .width('100%')
              .margin({ top: 2 })
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }

          Row({ space: 8 }) {
            Button(item.enabled ? '禁用' : '启用')
              .type(ButtonType.Normal)
              .height(30)
              .borderRadius(8)
              .fontSize(11)
              .backgroundColor(Theme.accentLight())
              .fontColor(Theme.accent())
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                this.toggle(item);
              })
            Blank()
            Button('删除')
              .type(ButtonType.Normal)
              .height(30)
              .borderRadius(8)
              .fontSize(11)
              .backgroundColor('#FDECEC')
              .fontColor($r('app.color.pcl_error'))
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                this.confirmRemove(item);
              })
          }
          .width('100%')
          .margin({ top: 8 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }, (item: ContentFile) => item.path + item.enabled)
  }

  @Builder
  onlineCard() {
    PclCard() {
      Column({ space: 8 }) {
        Row() {
          Column() {
            Text(this.kind === KIND_MOD ? '从 Modrinth 获取模组' : '从 Modrinth 获取光影')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.pcl_text_primary'))
            Text('目标版本：' + this.targetText())
              .fontSize(10)
              .fontColor($r('app.color.pcl_text_hint'))
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          if (this.showOnline) {
            Text('收起')
              .fontSize(11)
              .fontColor($r('app.color.pcl_text_secondary'))
              .onClick(() => {
                this.showOnline = false;
                this.hits = [];
              })
          } else {
            Text('展开')
              .fontSize(11)
              .fontColor(Theme.accent())
              .onClick(() => {
                this.showOnline = true;
              })
          }
        }
        .width('100%')

        if (this.showOnline) {
          PclInput({
            placeholder: this.kind === KIND_MOD ? '搜索模组，如 sodium' : '搜索光影，如 complementary',
            text: this.query,
            onTextChange: (v: string) => {
              this.query = v;
            }
          })
          PclButton({
            label: this.searching ? '搜索中…' : '搜索',
            kind: 'primary',
            btnHeight: 42,
            disabled: this.searching,
            onTap: () => {
              this.doSearch();
            }
          })

          if (this.kind === KIND_MOD && this.loaderId().length === 0) {
            Text('当前版本未识别到 Forge/Fabric 等加载器，搜索结果可能不匹配；模组本身也需要对应加载器才能生效。')
              .fontSize(10)
              .lineHeight(16)
              .fontColor($r('app.color.pcl_warn'))
              .width('100%')
          }
          if (this.kind === KIND_SHADER) {
            Text('光影需要 Iris（Fabric）或 OptiFine 才能加载，本页只负责把文件放进 shaderpacks 目录。')
              .fontSize(10)
              .lineHeight(16)
              .fontColor($r('app.color.pcl_text_hint'))
              .width('100%')
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }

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

    if (this.showOnline) {
      if (this.searching && this.hits.length === 0) {
        Row({ space: 8 }) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color(Theme.accent())
          Text('正在从 Modrinth 获取推荐模组…')
            .fontSize(11)
            .fontColor($r('app.color.pcl_text_secondary'))
        }
        .width('100%')
        .padding({ top: 8, bottom: 8 })
        .justifyContent(FlexAlign.Center)
      }
      if (!this.searching && this.hits.length > 0) {
        Row() {
          Blank()
          Button('加载更多推荐')
            .type(ButtonType.Normal)
            .height(30)
            .borderRadius(8)
            .fontSize(11)
            .backgroundColor(Theme.accentLight())
            .fontColor(Theme.accent())
            .onClick(() => {
              this.loadMore();
            })
        }
        .width('100%')
      }
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Start }) {
        ForEach(this.hits, (hit: ModHit) => {
          Column() {
            PclCard() {
              Column() {
            Row({ space: 8 }) {
              PclAvatar({ name: hit.title, avatarSize: 34 })
              Column() {
                Text(hit.title)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.pcl_text_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('by ' + hit.author + ' · ' + Modrinth.formatDownloads(hit.downloads) + ' 次下载')
                  .fontSize(9)
                  .fontColor($r('app.color.pcl_text_hint'))
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')

            Text(hit.description)
              .fontSize(10)
              .lineHeight(16)
              .fontColor($r('app.color.pcl_text_secondary'))
              .width('100%')
              .margin({ top: 6 })
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Row() {
              Blank()
              Button(this.installing === hit.project_id ? '安装中…' : '安装')
                .type(ButtonType.Normal)
                .height(30)
                .borderRadius(8)
                .fontSize(11)
                .backgroundColor(Theme.accent())
                .fontColor(Theme.onAccent())
                .padding({ left: 16, right: 16 })
                .enabled(this.installing.length === 0)
                .onClick(() => {
                  this.install(hit);
                })
            }
            .width('100%')
            .margin({ top: 8 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        }
        .width(this.isWide ? '48%' : '100%')
        .margin({ bottom: 8 })
      }, (hit: ModHit) => hit.project_id)
      }
      .width('100%')
      if (!this.searching && this.hits.length > 0) {
        Button(this.loadingMore ? '正在加载…' : '加载更多推荐')
          .type(ButtonType.Normal)
          .height(36)
          .borderRadius(9)
          .fontSize(11)
          .backgroundColor($r('app.color.pcl_card'))
          .fontColor(Theme.accent())
          .border({ width: 1, color: Theme.accent() })
          .enabled(!this.loadingMore)
          .onClick(() => {
            this.loadMore();
          })
          .margin({ top: 4 })
      }
    }
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Text('资源')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.pcl_text_primary'))
          Blank()
          Text(this.contentDir().length > 0 ? 'mods / shaderpacks' : '未设置目录')
            .fontSize(10)
            .fontColor($r('app.color.pcl_text_hint'))
        }
        .width('100%')

        Flex({ wrap: FlexWrap.Wrap }) {
          this.kindTab('模组', KIND_MOD)
          this.kindTab('光影', KIND_SHADER)
          this.kindTab('存档', KIND_SAVE)
          this.kindTab('资源包', KIND_PACK)
        }
        .width('100%')
        .padding(4)
        .backgroundColor($r('app.color.pcl_card'))
        .borderRadius(10)

        if (this.kind === KIND_MOD || this.kind === KIND_SHADER) {
          this.installedCard()
          this.onlineCard()
        } else {
          this.dataCard()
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
