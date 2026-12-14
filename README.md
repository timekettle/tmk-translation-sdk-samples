# Tmk Translation SDK 开发指南

## SDK 1.4.1 示例

| 示例 | SDK 依赖 | 初始化配置 |
| --- | --- | --- |
| [Android](Android/README.md) | Maven Central 的 `co.timekettle.translation:tmk-translation-sdk:1.4.1` | [SampleSdkConfig.kt](Android/app/src/main/java/co/timekettle/translation/sample/SampleSdkConfig.kt) |
| [iOS](iOS) | CocoaPods 的 `TmkTranslationSDK` 1.4.1 | [DemoSDKConfigurationFactory.swift](iOS/SDKDemo/Demo/Home/Service/DemoSDKConfigurationFactory.swift) |
| [Flutter](Flutter/apps/tmk_translation_demo/README.md) | pub.dev 的 `tmk_translation_flutter` 1.4.1 | [tmk_translation_api_adapter.dart](Flutter/apps/tmk_translation_demo/lib/src/tmk_translation_api_adapter.dart) |

三端示例都在初始化时将房间和通道请求的设备型号标识 `deviceModel` 设为 `saas-test`。接入自己的应用时，可省略这项配置，沿用默认值 `saas`。切换网络环境不会改变默认值。

Android 和 iOS 原生示例还提供独立的离线语音识别（ASR）、文本翻译（MT）和语音合成（TTS）。Flutter 示例使用公开的 Session API。

## 一、产品简介

Tmk Translation SDK 是时空壶统一的实时语音翻译能力封装，为开发者提供了一套全链路的语音翻译解决方案。该 SDK 整合了 **语音识别（ASR）** 、 **智能翻译（MT/LLM）** 和 **文本转语音（TTS）** 三大核心能力，支持在 Android 和 iOS 平台上快速集成，实现高质量的实时语音翻译功能。

**核心能力与支持**

- **全链路翻译** ：提供从语音输入到语音输出的完整翻译链路，包括语音识别、机器翻译和大模型翻译和语音合成。音频输入输出是 **16 kHz 采样率、16\-bit 位深的 PCM**。

- **多平台支持** ：同时支持 Android 和 iOS 两大主流移动平台。

- **丰富的语种** ：

    - **在线模式** ：支持 55 种语种，覆盖 109 种口音。

    ```JSON
    {
      "en-US": "英语(美国)",
      "en-GB": "英语(英国)",
      "en-IE": "英语(爱尔兰)",
      "en-CA": "英语(加拿大)",
      "en-AU": "英语(澳大利亚)",
      "en-NZ": "英语(新西兰)",
      "en-IN": "英语(印度)",
      "en-PH": "英语(菲律宾)",
      "en-ZA": "英语(南非)",
      "en-KE": "英语(肯尼亚)",
      "en-TZ": "英语(坦桑尼亚)",
      "en-NG": "英语(尼日利亚)",
      "en-GH": "英语(加纳)",
      "en-SG": "英语(新加坡)",
      "zh-CN": "中文(简体)",
      "zh-TW": "中文(繁体)",
      "zh-HK": "中文(粤语)",
      "fr-FR": "法语(法国)",
      "fr-CA": "法语(加拿大)",
      "es-MX": "西班牙语(墨西哥)",
      "es-ES": "西班牙语(西班牙)",
      "es-US": "西班牙语(美国)",
      "es-HN": "西班牙语(洪都拉斯)",
      "es-NI": "西班牙语(尼加拉瓜)",
      "es-PA": "西班牙语(巴拿马)",
      "es-CR": "西班牙语(哥斯达黎加)",
      "es-AR": "西班牙语(阿根廷)",
      "es-CL": "西班牙语(智利)",
      "es-BO": "西班牙语(玻利维亚)",
      "es-CO": "西班牙语(哥伦比亚)",
      "es-DO": "西班牙语(多米尼克)",
      "es-EC": "西班牙语(厄瓜多尔)",
      "es-GT": "西班牙语(危地马拉)",
      "es-PE": "西班牙语(秘鲁)",
      "es-PR": "西班牙语(波多黎各)",
      "es-PY": "西班牙语(巴拉圭)",
      "es-UY": "西班牙语(乌拉圭)",
      "es-VE": "西班牙语(委内瑞拉)",
      "es-SV": "西班牙语(萨尔瓦多)",
      "pt-PT": "葡萄牙语(葡萄牙)",
      "pt-BR": "葡萄牙语(巴西)",
      "de-DE": "德语(德国)",
      "it-IT": "意大利语(意大利)",
      "ru-RU": "俄语(俄罗斯)",
      "ar-EG": "阿拉伯语(埃及)",
      "ar-DZ": "阿拉伯语(阿尔及利亚)",
      "ar-TN": "阿拉伯语(突尼斯)",
      "ar-MA": "阿拉伯语(摩洛哥)",
      "ar-SA": "阿拉伯语(沙特阿拉伯)",
      "ar-OM": "阿拉伯语(阿曼)",
      "ar-AE": "阿拉伯语(阿联酋)",
      "ar-QA": "阿拉伯语(卡塔尔)",
      "ar-BH": "阿拉伯语(巴林)",
      "ar-IQ": "阿拉伯语(伊拉克)",
      "ar-JO": "阿拉伯语(约旦)",
      "ar-KW": "阿拉伯语(科威特)",
      "ar-LB": "阿拉伯语(黎巴嫩)",
      "ar-PS": "阿拉伯语(巴勒斯坦)",
      "ar-IL": "阿拉伯语(以色列)",
      "ja-JP": "日语(日本)",
      "ko-KR": "韩语(韩国)",
      "id-ID": "印尼语(印尼)",
      "hi-IN": "印地语(印度)",
      "th-TH": "泰语(泰国)",
      "te-IN": "泰卢固语(印度)",
      "ta-IN": "泰米尔语(印度)",
      "ta-SG": "泰米尔语(新加坡)",
      "ta-LK": "泰米尔语(斯里兰卡)",
      "ta-MY": "泰米尔语(马来西亚)",
      "ur-PK": "乌尔都语(巴基斯坦)",
      "ur-IN": "乌尔都语(印度)",
      "vi-VN": "越南语(越南)",
      "ms-MY": "马来语(马来西亚)",
      "nb-NO": "挪威语(挪威)",
      "sv-SE": "瑞典语(瑞典)",
      "fi-FI": "芬兰语(芬兰)",
      "da-DK": "丹麦语(丹麦)",
      "nl-NL": "荷兰语(荷兰)",
      "ca-ES": "加泰罗尼亚语(西班牙)",
      "he-IL": "希伯来语(以色列)",
      "el-GR": "希腊语(希腊)",
      "hu-HU": "匈牙利语(匈牙利)",
      "pl-PL": "波兰语(波兰)",
      "cs-CZ": "捷克语(捷克)",
      "sk-SK": "斯洛伐克语(斯洛伐克)",
      "ro-RO": "罗马尼亚语(罗马尼亚)",
      "sl-SI": "斯洛文尼亚语(斯洛文尼亚)",
      "hr-HR": "克罗地亚语(克罗地亚)",
      "bg-BG": "保加利亚语(保加利亚)",
      "tr-TR": "土耳其语(土耳其)",
      "uk-UA": "乌克兰语(乌克兰)",
      "is-IS": "冰岛语(冰岛)",
      "fil-PH": "菲律宾语(菲律宾)",
      "bn-IN": "孟加拉语(印度)",
      "my-MM": "缅甸语(缅甸)",
      "fa-IR": "波斯语(伊朗)",
      "sw-KE": "斯瓦希里语(肯尼亚)",
      "sw-TZ": "斯瓦希里语(坦桑尼亚)",
      "mn-MN": "蒙古语(蒙古)",
      "uz-UZ": "乌兹别克语(乌兹别克斯坦)",
      "sr-RS": "塞尔维亚语(塞尔维亚)",
      "lt-LT": "立陶宛语(立陶宛)",
      "az-AZ": "阿塞拜疆语(阿塞拜疆)",
      "ka-GE": "格鲁吉亚语(格鲁吉亚)",
      "lv-LV": "拉脱维亚语(拉脱维亚)",
      "et-EE": "爱沙尼亚语(爱沙尼亚)",
      "lo-LA": "老挝语(老挝语（老挝))",
      "sq-AL": "阿尔巴尼亚语(阿尔巴尼亚)",
      "km-KH": "高棉语(柬埔寨)",
      "ne-NP": "尼泊尔语(尼泊尔)"
    }
    ```

    - **离线模式** ：支持 11 种语种（中、英、日、韩、法、西、俄、德、意、阿、泰）的“主要语种\-其他语种”的互译，满足无网络环境下的翻译需求。

        ```Plain Text
        {
          "zh": "中文",
          "en": "英语",
          "ja": "日语",
          "ko": "韩语",
          "fr": "法语",
          "es": "西班牙语",
          "ru": "俄语",
          "de": "德语",
          "it": "意大利语",
          "ar": "阿拉伯语",
          "th": "泰语"
        }
        ```

        目前支持有限语言对如下：

        1. **中文翻译对：**中文普通话\-英语、中文普通话\-日语、中文普通话\-西语、中文普通话\-俄语、中文普通话\-韩语、中文普通话\-德语、中文普通话\-法语、中文普通话\-意大利语、中文普通话\-阿拉伯语、**中文普通话\-泰语**

        2. **英文翻译对：**英语\-中文普通话、英语\-日语、英语\-西语、英语\-俄语、英语\-韩语、英语\-德语、英语\-法语、英语\-意大利语、英语\-阿拉伯语、**英语\-泰语**

## 二、快速体验

下载 [Demo App](https://www.pgyer.com/tmktranslationsample)（安装密码 `tmktrans`），或按以下步骤运行示例源码。请向时空壶技术团队申请 App ID 和 App Secret，并避免将凭据提交到版本库。

### Android

1. 在 `~/.gradle/gradle.properties` 中设置 `TMK_SAMPLE_APP_ID` 和 `TMK_SAMPLE_APP_SECRET`，也可以使用同名环境变量。
2. 用 Android Studio 打开 [Android](Android) 目录。工程从 Maven Central 下载正式版 SDK，通过公开的 Jiagouyun Maven 仓库解析相关依赖，无需 GitHub 访问令牌。
3. 选择 API 28 或更高版本的设备，运行 `app`。

### iOS

1. 将 [LocalSecrets.example.xcconfig](iOS/SDKDemo/Config/LocalSecrets.example.xcconfig) 复制为同目录的 `LocalSecrets.xcconfig`，填入 `TMK_SAMPLE_APP_ID` 和 `TMK_SAMPLE_APP_SECRET`。
2. 进入 `iOS` 目录并运行 `pod install --repo-update`。[Podfile](iOS/Podfile) 已声明 [Timekettle 公开 Spec 源](https://github.com/timekettle/TmkTranslationSDK-iOS) 和 CocoaPods CDN。
3. 在 Xcode 中打开 `SDKDemo.xcworkspace`，选择 `SDKDemo`，在 iOS 15.0 或更高版本的设备上运行。

### Flutter

进入 [Flutter 示例目录](Flutter/apps/tmk_translation_demo)，运行 `flutter pub get`。按[运行说明](Flutter/apps/tmk_translation_demo/README.md)配置凭据和目标设备，再运行 `flutter run`。Flutter 示例要求 Android API 28 或 iOS 17.0 及以上版本。

### 体验离线原子能力

在 Android 或 iOS 原生示例首页选择「原子能力」，选择语言和要使用的能力，点击「一键就绪」。首次使用时请联网完成鉴权和模型准备。状态就绪后，可分别录音识别、输入文本翻译或合成语音。翻译输入上限随源语种变化，请按页面提示调整文本。

## 三、架构和业务说明

请参阅[架构及业务流程](https://docs.timekettle.co/docs/concepts/architecture)。

## 四、接入文档

- [快速开始](https://docs.timekettle.co/docs/getting-started/quickstart)
- [Android 初始化与鉴权](https://docs.timekettle.co/docs/api/android/init-auth)
- [iOS 初始化与鉴权](https://docs.timekettle.co/docs/api/ios/init-auth)
- [Flutter 示例与公开 API](Flutter/README.md)
- [对话业务数据处理逻辑](https://docs.timekettle.co/docs/concepts/conversation-data-flow)

## 五、技术支持

如有问题，请联系[时空壶技术团队](mailto:mobile@timekettle.co)。
