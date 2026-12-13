import { pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'EMCLClip';
const DOMAIN: number = 0x0001;

/** 系统剪贴板封装，用于复制启动命令 / 地址 */
export class Clipboard {
  static async copy(text: string): Promise<boolean> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      await board.setData(data);
      return true;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'copy failed');
      return false;
    }
  }
}
