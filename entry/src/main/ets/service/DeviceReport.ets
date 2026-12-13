import { deviceInfo } from '@kit.BasicServicesKit';
import { bundleManager } from '@kit.AbilityKit';
import { common } from '@kit.AbilityKit';
import { connection } from '@kit.NetworkKit';
import { radio } from '@kit.TelephonyKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Http, HttpResult } from './Http';

const TAG: string = 'EMCLReport';
const DOMAIN: number = 0x0001;

/** 上报地址与内置上报密钥（与开发者官网 /api/harmony/device 对应）。 */
const REPORT_URL: string = 'https://api.emcl.life/api/harmony/device';
const REPORT_KEY: string = 'emcl-harmony-device-2026';
const PREFS_NAME: string = 'emcl_harmony_report';
const APP_NAME: string = 'EMCL 鸿蒙版';

/** 设备与网络环境快照。字段名与开发者官网 API 的 JSON 约定一致。 */
class ReportPayload {
  deviceId: string = '';
  platform: string = 'harmonyos';
  variant: string = 'phone';
  model: string = '';
  brand: string = '';
  deviceType: string = '';
  os: string = '';
  sdk: string = '';
  arch: string = '';
  app: string = APP_NAME;
  packageName: string = 'com.emcl.launcher';
  version: string = '';
  appId: string = '';
  fingerprint: string = '';
  netType: string = 'unknown';
  netCarrier: string = '';
  localIp: string = '';
}

/**
 * 启动时上报鸿蒙版运行环境。
 *
 * 用途：开发者官网记录鸿蒙版安装量与运行环境；被改包重签后
 * `appId` / `fingerprint` 与官方构建不同，可在官网设备列表中直接看出。
 * 任何失败都只写日志，绝不影响启动。
 */
export class DeviceReport {
  static async report(context: common.UIAbilityContext): Promise<void> {
    try {
      const payload: ReportPayload = await DeviceReport.collect(context);
      const body: string = JSON.stringify(payload);
      const headers: Record<string, string> = {
        'Content-Type': 'application/json',
        'X-EMCL-Harmony-Key': REPORT_KEY,
        'User-Agent': 'EMCL-Harmony/' + payload.version
      };
      const res: HttpResult = await Http.postJson(REPORT_URL, body, headers);
      if (res.ok) {
        hilog.info(DOMAIN, TAG, 'launch report ok %{public}s', payload.deviceId);
      } else {
        hilog.warn(DOMAIN, TAG, 'launch report failed: %{public}s', res.error);
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'launch report exception');
    }
  }

  private static async collect(context: common.UIAbilityContext): Promise<ReportPayload> {
    const payload: ReportPayload = new ReportPayload();
    payload.deviceId = await DeviceReport.deviceId(context);

    try {
      payload.model = deviceInfo.productModel;
      payload.brand = deviceInfo.brand;
      payload.deviceType = deviceInfo.deviceType;
      payload.os = deviceInfo.osFullName;
      payload.sdk = String(deviceInfo.sdkApiVersion);
      payload.arch = deviceInfo.abiList;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'deviceInfo unavailable');
    }

    const isPc: boolean = payload.deviceType === '2in1' || payload.deviceType === 'pc';
    payload.variant = isPc ? 'pc' : 'phone';

    try {
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_SIGNATURE_INFO);
      payload.packageName = info.name;
      payload.version = info.versionName;
      if (info.signatureInfo !== undefined) {
        payload.appId = info.signatureInfo.appId;
        payload.fingerprint = info.signatureInfo.fingerprint;
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'bundleInfo unavailable');
    }

    DeviceReport.fillNetwork(payload);
    return payload;
  }

  /** 当前默认网络的类型、本机地址与运营商；无网络时保持 unknown。 */
  private static fillNetwork(payload: ReportPayload): void {
    try {
      const net: connection.NetHandle = connection.getDefaultNetSync();
      if (net !== undefined && net.netId !== 0) {
        try {
          const caps: connection.NetCapabilities = connection.getNetCapabilitiesSync(net);
          const names: string[] = [];
          for (let i = 0; i < caps.bearerTypes.length; i++) {
            names.push(DeviceReport.bearerName(caps.bearerTypes[i]));
          }
          if (names.length > 0) {
            payload.netType = names.join('+');
          }
        } catch (e) {
          hilog.warn(DOMAIN, TAG, 'net capabilities unavailable');
        }

        try {
          const props: connection.ConnectionProperties = connection.getConnectionPropertiesSync(net);
          if (props.linkAddresses !== undefined && props.linkAddresses.length > 0) {
            payload.localIp = props.linkAddresses[0].address.address;
          }
        } catch (e) {
          hilog.warn(DOMAIN, TAG, 'link address unavailable');
        }

        try {
          // 2in1 / 平板没有蜂窝模块时这里会抛异常，忽略即可。
          payload.netCarrier = radio.getOperatorNameSync(0);
        } catch (e) {
          payload.netCarrier = '';
        }
      } else {
        payload.netType = 'none';
      }
    } catch (e) {
      payload.netType = 'none';
    }
  }

  private static bearerName(type: connection.NetBearType): string {
    if (type === connection.NetBearType.BEARER_WIFI) {
      return 'wifi';
    }
    if (type === connection.NetBearType.BEARER_CELLULAR) {
      return 'cellular';
    }
    if (type === connection.NetBearType.BEARER_ETHERNET) {
      return 'ethernet';
    }
    if (type === connection.NetBearType.BEARER_VPN) {
      return 'vpn';
    }
    if (type === connection.NetBearType.BEARER_BLUETOOTH) {
      return 'bluetooth';
    }
    return 'other';
  }

  /** 首次启动生成安装标识并持久化，后续启动复用。 */
  private static async deviceId(context: common.UIAbilityContext): Promise<string> {
    const fresh: string = 'hs-' + Date.now().toString(36) + '-' + Math.random().toString(36).substring(2, 10);
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, PREFS_NAME);
      const existing: preferences.ValueType = await store.get('deviceId', '');
      if (typeof existing === 'string' && existing.length > 0) {
        return existing;
      }
      await store.put('deviceId', fresh);
      await store.flush();
      return fresh;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'device id store unavailable');
      return fresh;
    }
  }
}
