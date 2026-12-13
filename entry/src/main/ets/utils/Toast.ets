import { UIContext } from '@kit.ArkUI';

/**
 * 轻提示封装。
 * API 24 起全局 promptAction.showToast 已废弃，统一走 UIContext 上的 PromptAction，
 * 这样在分屏、多窗口下也能定位到正确的窗口。
 */
export class Toast {
  static show(ctx: UIContext, message: string): void {
    try {
      ctx.getPromptAction().showToast({ message: message, duration: 2000 });
    } catch (e) {
      // 提示失败不应影响主流程
    }
  }
}
