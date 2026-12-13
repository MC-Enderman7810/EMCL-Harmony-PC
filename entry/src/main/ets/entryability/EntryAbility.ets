import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window, display } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DeviceReport } from '../service/DeviceReport';

const TAG: string = 'EMCL';
const DOMAIN: number = 0x0001;

/**
 * 应用入口 Ability。
 *
 * Pura 90 适配要点：
 * 1. 1320x2856 / 560dpi，逻辑宽度约 377vp，所有尺寸一律用 vp/fp，禁止写死 px。
 * 2. 顶部为居中挖孔（cutout 位于状态栏区域），因此必须开启沉浸式布局，
 *    再把状态栏高度作为安全区内边距下发给页面，避免内容与挖孔/状态栏重叠。
 * 3. setWindowLayoutFullScreen 之后页面自行处理安全区，背景色可延伸至屏幕边缘。
 */
export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onCreate');
    // 启动即上报设备 / 网络环境到开发者官网；失败只影响日志，不影响启动。
    DeviceReport.report(this.context);
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onWindowStageCreate');
    windowStage.loadContent('pages/Index', (err: BusinessError) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
      // 内容加载完成后开启沉浸式，避免启动瞬间背景闪烁
      this.enableImmersive(windowStage);
    });

    try {
      const mainWindow: window.Window = windowStage.getMainWindowSync();
      mainWindow.setWindowSystemBarProperties({
        statusBarContentColor: '#000000',
        navigationBarContentColor: '#000000'
      }).catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'setWindowSystemBarProperties failed: %{public}s', JSON.stringify(e));
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'getMainWindowSync failed');
    }
  }

  /**
   * 开启沉浸式并把安全区高度写入 AppStorage，供页面避让挖孔与状态栏。
   */
  private enableImmersive(windowStage: window.WindowStage): void {
    try {
      const mainWindow: window.Window = windowStage.getMainWindowSync();
      mainWindow.setWindowLayoutFullScreen(true).catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'setWindowLayoutFullScreen failed: %{public}s', JSON.stringify(e));
      });

      // 状态栏（含顶部挖孔）高度
      const sysArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const statusHeightPx: number = sysArea.topRect.height;
      // 底部导航条高度
      const navArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const navHeightPx: number = navArea.bottomRect.height;
      // 挖孔所在区域（Pura 90 居中挖孔，取 topRect 已覆盖，这里仅用于诊断日志）
      const cutArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);

      const density: number = this.getDensity(mainWindow);
      const statusVp: number = statusHeightPx / density;
      const navVp: number = navHeightPx / density;

      AppStorage.setOrCreate('safeTop', statusVp);
      AppStorage.setOrCreate('safeBottom', navVp);

      hilog.info(DOMAIN, TAG,
        'avoid area -> status:%{public}fvp nav:%{public}fvp cutout:%{public}dpx density:%{public}f',
        statusVp, navVp, cutArea.topRect.height, density);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'enableImmersive error');
    }
  }

  /**
   * 取屏幕密度（Pura 90 为 3.5），用于把 px 安全区换算成 vp。
   */
  private getDensity(mainWindow: window.Window): number {
    try {
      const prop: display.Display = display.getDefaultDisplaySync();
      if (prop.densityDPI > 0) {
        return prop.densityDPI / 160;
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'getDefaultDisplaySync failed');
    }
    return 3.5;
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onForeground');
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onBackground');
  }
}
