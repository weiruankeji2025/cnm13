/**
 * cnm13 鸿蒙端订阅拉取（NetworkKit http）。
 *
 * 只负责把订阅 URL 拉成文本 + 解析 subscription-userinfo 响应头
 * （流量/到期），节点解析走 Subscription.ets 的 parseSubscription。
 * 拉取失败抛错给 UI 如实展示，不返回空文本假装成功。
 *
 * 状态：未经 DevEco Studio 编译、未真机验证。http API 形状按
 * HarmonyOS NEXT NetworkKit 文档写，接手时以 DevEco SDK 声明为准核。
 * 需要 module.json5 声明 ohos.permission.INTERNET（已声明）。
 */
import { http } from '@kit.NetworkKit';

/** 一次订阅拉取结果。流量字段来自 subscription-userinfo 头，缺省为 0。 */
export interface SubscriptionFetchResult {
  body: string;
  uploadBytes: number;
  downloadBytes: number;
  totalBytes: number;
  expireAtMs: number;
}

function parseUserInfoHeader(header: string | undefined,
  result: SubscriptionFetchResult): void {
  if (header === undefined) {
    return;
  }
  // 形如 upload=123; download=456; total=789; expire=1700000000
  for (const part of header.split(';')) {
    const eq: number = part.indexOf('=');
    if (eq <= 0) {
      continue;
    }
    const key: string = part.substring(0, eq).trim();
    const value: number = parseInt(part.substring(eq + 1).trim());
    if (isNaN(value)) {
      continue;
    }
    switch (key) {
      case 'upload':
        result.uploadBytes = value;
        break;
      case 'download':
        result.downloadBytes = value;
        break;
      case 'total':
        result.totalBytes = value;
        break;
      case 'expire':
        result.expireAtMs = value * 1000;
        break;
      default:
        break;
    }
  }
}

/**
 * 拉取订阅文本。超时 15s 连接 / 30s 读取（与 Dart 版 15s 量级一致）。
 * 非 200 抛错并带状态码；网络异常原样上抛。
 */
export async function fetchSubscription(url: string):
  Promise<SubscriptionFetchResult> {
  const request: http.HttpRequest = http.createHttp();
  try {
    const response: http.HttpResponse = await request.request(url, {
      method: http.RequestMethod.GET,
      header: {
        'User-Agent': 'cnm13',
        'Accept': '*/*',
      },
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 15000,
      readTimeout: 30000,
    });
    if (response.responseCode !== 200) {
      throw new Error('订阅拉取失败：HTTP ' + response.responseCode.toString());
    }
    const result: SubscriptionFetchResult = {
      body: response.result as string,
      uploadBytes: 0,
      downloadBytes: 0,
      totalBytes: 0,
      expireAtMs: 0,
    };
    // 响应头键名大小写以服务端为准，两个常见写法都查。
    parseUserInfoHeader(
      response.header['subscription-userinfo'] ??
        response.header['Subscription-Userinfo'],
      result);
    return result;
  } finally {
    request.destroy();
  }
}
