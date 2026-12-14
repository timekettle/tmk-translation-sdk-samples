# Android 示例

示例直接使用 Maven Central 上的 `co.timekettle.translation:tmk-translation-sdk:1.4.1`，无需 SDK 源码或 GitHub Packages 凭据。应用版本与 [gradle.properties](./gradle.properties) 中的 `TMK_SDK_VERSION` 一致。

## 构建与运行

1. 用 Android Studio 打开 `Android` 目录。运行示例需要 Android 9（API 28）或更高版本的 `arm64-v8a` 设备。
2. 在环境变量或本机 `~/.gradle/gradle.properties` 中配置测试凭据。环境变量优先。

   ```properties
   TMK_SAMPLE_APP_ID=your_app_id
   TMK_SAMPLE_APP_SECRET=your_app_secret
   ```

   Gradle 会将这两个值写入应用的 `BuildConfig`。请勿提交真实凭据或对外分发含生产密钥的示例 APK。

3. 在 `Android` 目录执行以下命令，或在 Android Studio 中运行 `app`。

   ```bash
   ./gradlew :app:assembleDebug
   ```

如需切换到 Maven Central 尚未提供的预发布版本，请修改 `TMK_SDK_VERSION`。[仓库配置](./settings.gradle.kts) 将 GitHub Packages 作为兜底来源。仅在需要访问该来源时，才需在本机 Gradle 配置中填写 `gpr.user` 和具备读取包权限的 `gpr.key`。

## 配置设备型号

1.4.1 新增 `setDeviceModel`。[SampleSdkConfig](./app/src/main/java/co/timekettle/translation/sample/SampleSdkConfig.kt) 在初始化时显式标记示例流量。

```kotlin
val config = TmkTransGlobalConfig.Builder()
    .setAuth(BuildConfig.TMK_SAMPLE_APP_ID, BuildConfig.TMK_SAMPLE_APP_SECRET)
    .setOnlineAuthContext(tenantId = "timekettle")
    .setDeviceModel(TmkTransGlobalConfig.TEST_DEVICE_MODEL)
    .build()
```

示例值为 `saas-test`。正式应用可省略这一调用以使用默认值 `saas`，或传入自己的型号。SDK 会去除首尾 ASCII 空白，仅接受 ASCII 字母、数字、点、下划线和连字符。空值或非法值会回退到默认值。

## 体验离线原子能力

1. 在首页选择「原子能力」并设置源语言和目标语言。该场景仅支持离线模式。
2. 点击「一键就绪」，默认准备源语言 ASR、源语言到目标语言的 MT 和目标语言 TTS。首次下载模型需要联网。也可以在「对象管理」中选择能力、下载模型并创建对象。
3. 允许麦克风权限后进行语音识别，或直接输入原文。点击「MT 翻译」获取译文，再点击播放按钮体验 TTS。播放原文需要先创建源语言 TTS 对象。

[AtomicDemoEnvironment](./app/src/main/java/co/timekettle/translation/sample/AtomicDemoEnvironment.kt) 按所选能力鉴权并准备模型。[AtomicDemoViewModel](./app/src/main/java/co/timekettle/translation/sample/AtomicDemoViewModel.kt) 展示如何使用 `Scenario.ATOMIC` 创建房间和通道，分别调用 `createAsr`、`createMt` 和 `createTts`，以及如何取消请求和释放资源。
