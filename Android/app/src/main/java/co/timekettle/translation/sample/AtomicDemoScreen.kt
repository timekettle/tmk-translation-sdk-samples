package co.timekettle.translation.sample

import android.Manifest
import android.app.Application
import android.content.pm.PackageManager
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import cafe.adriel.voyager.core.screen.Screen
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import co.timekettle.translation.enums.TmkAtomicMode

@Composable
internal fun AtomicSynthesisProgress(state: AtomicDemoViewState) {
    Column(Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
        Text(
            state.synthesisProgressLabel,
            modifier = Modifier.testTag("atomic-tts-progress-label"),
            style = MaterialTheme.typography.labelSmall,
        )
        Spacer(Modifier.height(4.dp))
        val progress = state.synthesisProgress
        if (progress != null) {
            LinearProgressIndicator(
                progress = { progress },
                modifier = Modifier.fillMaxWidth().testTag("atomic-tts-progress-bar"),
            )
        } else if (state.synthesisUi.busy) {
            LinearProgressIndicator(Modifier.fillMaxWidth().testTag("atomic-tts-progress-bar"))
        }
        Text(
            "合成进度不代表播放完成",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

data class AtomicDemoScreen(
    val mode: TmkAtomicMode = TmkAtomicMode.ALL,
    val source: String,
    val target: String,
    val useRoom: Boolean = false,
) : Screen {
    @OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class, ExperimentalFoundationApi::class)
    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val focusManager = LocalFocusManager.current
        val keyboardController = LocalSoftwareKeyboardController.current
        val inputBounds = remember { AtomicDemoInputBounds() }
        val model =
            remember(mode, source, target, useRoom) {
                AtomicDemoViewModel(
                    context.applicationContext as Application,
                    mode,
                    source,
                    target,
                    useRoom,
                )
            }
        val state by model.state.collectAsState()
        var sourceValue by remember(model) { mutableStateOf(TextFieldValue(state.sourceText)) }
        val translatedScroll = rememberScrollState()
        val mtInputHint = state.mtInputHint.takeIf { model.capabilityAvailable("MT") }
        val mtInputHintRequester = remember { BringIntoViewRequester() }
        var showObjects by remember { mutableStateOf(false) }
        var showStatus by remember { mutableStateOf(false) }
        val openObjectManager = {
            model.refreshModelStatuses()
            showObjects = true
        }
        LaunchedEffect(state.sourceText) {
            // Local edits already own their selection/composition; only SDK updates follow the
            // tail.
            if (sourceValue.text != state.sourceText) {
                sourceValue = TextFieldValue(state.sourceText, TextRange(state.sourceText.length))
            }
        }
        LaunchedEffect(state.translatedText, translatedScroll.maxValue) {
            translatedScroll.scrollTo(
                if (state.translatedText.isEmpty()) 0 else translatedScroll.maxValue
            )
        }
        LaunchedEffect(mtInputHint) {
            // 仅在提示出现或变化时滚动，避免后续识别结果持续抢占用户的滚动位置。
            if (mtInputHint != null) mtInputHintRequester.bringIntoView()
        }
        DisposableEffect(model) { onDispose { model.close() } }
        BackHandler {
            model.close()
            navigator.pop()
        }
        val permission =
            rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted
                ->
                Toast.makeText(
                        context,
                        if (granted) "权限已开启，请再次点击开始" else "请允许麦克风权限",
                        Toast.LENGTH_SHORT,
                    )
                    .show()
            }
        AtomicWorkspaceTheme {
            val colors = MaterialTheme.colorScheme
            val blue = colors.primary
            val muted = colors.onSurfaceVariant
            BoxWithConstraints(
                Modifier.fillMaxSize()
                    .background(colors.background)
                    .onGloballyPositioned { inputBounds.rootPosition = it.positionInRoot() }
                    .pointerInput(focusManager, keyboardController) {
                        observeOutsideInputTaps(inputBounds) {
                            focusManager.clearFocus()
                            keyboardController?.hide()
                        }
                    }
            ) {
                // 核心操作先占位，文本在剩余高度内伸缩；长文在卡内滚动，小窗口/大字号仍可整页滚动。
                val progressVisible = state.synthesisUi.busy || state.synthesisTerminal != null
                val minimumTextHeight =
                    (32 * LocalDensity.current.fontScale + 12).dp.coerceAtLeast(56.dp)
                val textAreaHeight =
                    ((maxHeight - 500.dp - if (progressVisible) 54.dp else 0.dp) / 2).coerceIn(
                        minimumTextHeight,
                        132.dp.coerceAtLeast(minimumTextHeight),
                    )
                Column(
                    Modifier.fillMaxSize()
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 44.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        TextButton(
                            onClick = {
                                model.close()
                                navigator.pop()
                            },
                            contentPadding = PaddingValues(0.dp),
                            modifier = Modifier.size(48.dp).semantics { contentDescription = "返回" },
                        ) {
                            Text("‹", fontSize = 28.sp)
                        }
                        Text(
                            "原子能力",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Medium,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            "离线 · ${mode.name}",
                            style = MaterialTheme.typography.labelSmall,
                            color = muted,
                        )
                        TextButton(
                            onClick = { showStatus = true },
                            contentPadding = PaddingValues(0.dp),
                            modifier =
                                Modifier.size(48.dp).semantics { contentDescription = "状态详情" },
                        ) {
                            Text("ⓘ", fontSize = 21.sp)
                        }
                    }
                    Surface(color = colors.secondaryContainer, shape = RoundedCornerShape(24.dp)) {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                atomicLanguageLabel(state.sourceLanguage),
                                style = MaterialTheme.typography.titleSmall,
                                modifier = Modifier.weight(1f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            TextButton(
                                onClick = model::swapLanguages,
                                enabled = state.ready && !state.setupBusy,
                                modifier =
                                    Modifier.size(48.dp).semantics { contentDescription = "交换语向" },
                                contentPadding = PaddingValues(0.dp),
                            ) {
                                Text("⇄", fontSize = 22.sp)
                            }
                            Text(
                                atomicLanguageLabel(state.targetLanguage),
                                style = MaterialTheme.typography.titleSmall,
                                textAlign = androidx.compose.ui.text.style.TextAlign.End,
                                modifier = Modifier.weight(1f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    Row(
                        Modifier.fillMaxWidth()
                            .padding(horizontal = 4.dp)
                            .heightIn(min = 52.dp)
                            .testTag("atomic-ready-row"),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        val selectedReady =
                            state.selectedCount > 0 &&
                                state.selectedReadyCount == state.selectedCount
                        Column(
                            Modifier.weight(1f).testTag("atomic-ready-status"),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Text(
                                if (state.setupBusy) "对象准备中"
                                else if (selectedReady) "所选对象已就绪" else "对象状态",
                                modifier = Modifier.fillMaxWidth(),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                style = MaterialTheme.typography.labelMedium,
                            )
                            Text(
                                "${state.selectedReadyCount}/${state.selectedCount} 项就绪",
                                modifier = Modifier.fillMaxWidth(),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                style = MaterialTheme.typography.bodySmall,
                                color = muted,
                            )
                        }
                        TextButton(
                            onClick = openObjectManager,
                            contentPadding = PaddingValues(horizontal = 4.dp),
                            modifier =
                                Modifier.weight(1f)
                                    .heightIn(min = 48.dp)
                                    .testTag("atomic-manage-objects"),
                        ) {
                            Text(
                                "对象管理",
                                modifier = Modifier.fillMaxWidth(),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                style = MaterialTheme.typography.labelMedium,
                            )
                        }
                        Button(
                            onClick = model::readySelected,
                            enabled = !state.setupBusy && state.selectedCount > 0 && !selectedReady,
                            modifier =
                                Modifier.weight(1f)
                                    .heightIn(min = 48.dp)
                                    .testTag("atomic-ready-action"),
                            contentPadding = PaddingValues(horizontal = 8.dp, vertical = 8.dp),
                        ) {
                            Text(
                                if (state.setupBusy) "就绪中…"
                                else if (selectedReady) "已就绪" else "一键就绪",
                                modifier = Modifier.fillMaxWidth(),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                            )
                        }
                    }
                    Row(
                        Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        listOf("ASR", "MT", "TTS").forEach { capability ->
                            val phase =
                                if (!model.capabilityAvailable(capability)) "未启用"
                                else
                                    when (capability) {
                                        "ASR" -> state.objectPhase("ASR")
                                        "MT" ->
                                            state.objectPhase("MT", target = state.targetLanguage)
                                        else -> state.objectPhase("TTS", state.targetLanguage)
                                    }
                            val available = phase in listOf("可用", "使用中")
                            Surface(
                                onClick = openObjectManager,
                                enabled = !state.setupBusy,
                                modifier = Modifier.weight(1f).testTag("atomic-status-$capability"),
                                color =
                                    if (available) colors.secondaryContainer else colors.surface,
                                shape = RoundedCornerShape(20.dp),
                            ) {
                                Text(
                                    "$capability · $phase",
                                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 8.dp),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = if (available) blue else muted,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                )
                            }
                        }
                    }
                    Card(
                        modifier = Modifier.testTag("atomic-source-card"),
                        shape = RoundedCornerShape(24.dp),
                        colors = CardDefaults.cardColors(containerColor = colors.surface),
                    ) {
                        Column(Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
                            AtomicTextCardHeading(
                                "原文",
                                atomicLanguageLabel(state.sourceLanguage),
                                "文本输入 / ASR",
                            )
                            if (model.capabilityAvailable("MT")) {
                                Text(state.mtInputCountLabel,
                                    modifier = Modifier.testTag("atomic-mt-input-count"),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = if (mtInputHint != null) colors.error else muted)
                            }
                            BasicTextField(
                                sourceValue,
                                { value ->
                                    if (
                                        value.text == sourceValue.text ||
                                            (!model.state.value.requestsBusy &&
                                                !model.state.value.recognitionActive)
                                    ) {
                                        sourceValue = value
                                        if (value.text != model.state.value.sourceText)
                                            model.setSourceText(value.text)
                                    }
                                },
                                readOnly = state.requestsBusy || state.recognitionActive,
                                modifier =
                                    Modifier.fillMaxWidth()
                                        .height(textAreaHeight)
                                        .onGloballyPositioned {
                                            inputBounds.text = it.boundsInRoot()
                                        },
                                textStyle =
                                    LocalTextStyle.current.copy(
                                        fontSize = 20.sp,
                                        color = colors.onSurface,
                                    ),
                                cursorBrush = SolidColor(blue),
                                decorationBox = { input ->
                                    Box(Modifier.fillMaxSize().padding(vertical = 6.dp)) {
                                        if (sourceValue.text.isEmpty())
                                            Text("输入文字，或开始语音识别", fontSize = 18.sp, color = muted)
                                        input()
                                    }
                                },
                            )
                            if (mtInputHint != null) {
                                Text(
                                    mtInputHint,
                                    modifier = Modifier.fillMaxWidth()
                                        .bringIntoViewRequester(mtInputHintRequester)
                                        .testTag("atomic-mt-input-hint"),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.error,
                                )
                            }
                            FlowRow(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    FilledTonalButton(
                                        onClick = {
                                            if (!model.capabilityAvailable("ASR")) {
                                                model.startRecognition()
                                                return@FilledTonalButton
                                            }
                                            val action = model.state.value.microphoneAction
                                            if (
                                                action == AtomicDemoRecognitionAction.START &&
                                                    ContextCompat.checkSelfPermission(
                                                        context,
                                                        Manifest.permission.RECORD_AUDIO,
                                                    ) != PackageManager.PERMISSION_GRANTED
                                            )
                                                permission.launch(Manifest.permission.RECORD_AUDIO)
                                            else model.toggleRecognition()
                                        },
                                        enabled =
                                            state.microphoneEnabled(true) &&
                                                (!state.setupBusy ||
                                                    state.microphoneAction !=
                                                        AtomicDemoRecognitionAction.START) &&
                                                state.objectReady("ASR"),
                                        modifier =
                                            Modifier.heightIn(min = 48.dp).semantics {
                                                contentDescription = state.microphoneLabel
                                            },
                                        contentPadding =
                                            PaddingValues(horizontal = 10.dp, vertical = 8.dp),
                                    ) {
                                        when {
                                            state.microphoneAction ==
                                                AtomicDemoRecognitionAction.WAIT ->
                                                CircularProgressIndicator(
                                                    Modifier.size(18.dp),
                                                    strokeWidth = 2.dp,
                                                )
                                            state.preparingRecognition ->
                                                Icon(AtomicCancelIcon, null, Modifier.size(18.dp))
                                            state.recording ->
                                                Icon(AtomicStopIcon, null, Modifier.size(18.dp))
                                            else ->
                                                Icon(
                                                    painterResource(
                                                        R.drawable.ic_atomic_microphone
                                                    ),
                                                    null,
                                                    Modifier.size(18.dp),
                                                )
                                        }
                                        Spacer(Modifier.width(4.dp))
                                        Text(
                                            when {
                                                state.preparingRecognition -> "取消准备"
                                                state.recording -> "ASR 停止"
                                                state.recognitionActive -> "结束中…"
                                                else -> "ASR 识别"
                                            },
                                            style = MaterialTheme.typography.labelMedium,
                                        )
                                    }
                                    if (state.recognitionActive)
                                        TextButton(
                                            onClick = model::cancelRecognition,
                                            contentPadding = PaddingValues(horizontal = 4.dp),
                                        ) {
                                            Text("取消", style = MaterialTheme.typography.labelMedium)
                                        }
                                }
                                AtomicSpeechActions(
                                    state = state,
                                    source = true,
                                    configured = model.capabilityAvailable("TTS"),
                                    blue = blue,
                                    muted = muted,
                                    onPlay = { model.speak(true) },
                                    onStop = model::stopSpeech,
                                )
                            }
                            if (
                                model.capabilityAvailable("TTS") &&
                                    state.synthesisSource &&
                                    (state.synthesisUi.busy || state.synthesisTerminal != null)
                            )
                                AtomicSynthesisProgress(state)
                        }
                    }
                    Button(
                        onClick = model::translate,
                        enabled =
                            state.capabilityButtonEnabled(true) &&
                                !state.setupBusy &&
                                state.objectReady("MT", target = state.targetLanguage) &&
                                state.sourceText.isNotBlank(),
                        modifier =
                            Modifier.fillMaxWidth()
                                .heightIn(min = 44.dp)
                                .testTag("atomic-translate"),
                        shape = RoundedCornerShape(24.dp),
                        contentPadding = PaddingValues(8.dp),
                    ) {
                        if (state.translationUi.loading) {
                            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                            Spacer(Modifier.width(8.dp))
                        }
                        Text(if (state.translationUi.loading) "翻译中…" else "MT 翻译")
                    }
                    Card(
                        modifier = Modifier.testTag("atomic-target-card"),
                        shape = RoundedCornerShape(24.dp),
                        colors = CardDefaults.cardColors(containerColor = colors.surface),
                    ) {
                        Column(
                            Modifier.padding(horizontal = 14.dp, vertical = 10.dp).fillMaxWidth()
                        ) {
                            AtomicTextCardHeading(
                                "译文",
                                atomicLanguageLabel(state.targetLanguage),
                                "MT 输出",
                            ) {
                                AtomicStreamControl(state.stream, state.synthesisUi.busy, model::setStream)
                            }
                            Text(
                                state.translatedText.ifEmpty { "翻译结果将显示在这里" },
                                fontSize = 20.sp,
                                color =
                                    if (state.translatedText.isEmpty()) muted else colors.onSurface,
                                modifier =
                                    Modifier.fillMaxWidth()
                                        .height(textAreaHeight)
                                        .padding(vertical = 8.dp)
                                        .verticalScroll(translatedScroll),
                            )
                            Row(
                                Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    "TTS ${state.objectPhase("TTS", state.targetLanguage)}",
                                    modifier = Modifier.weight(1f),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = muted,
                                )
                                AtomicSpeechActions(
                                    state = state,
                                    source = false,
                                    configured = model.capabilityAvailable("TTS"),
                                    blue = blue,
                                    muted = muted,
                                    onPlay = { model.speak(false) },
                                    onStop = model::stopSpeech,
                                )
                            }
                            if (
                                model.capabilityAvailable("TTS") &&
                                    !state.synthesisSource &&
                                    (state.synthesisUi.busy || state.synthesisTerminal != null)
                            )
                                AtomicSynthesisProgress(state)
                        }
                    }
                    Text(
                        state.status,
                        style = MaterialTheme.typography.labelSmall,
                        color = muted,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                    )
                }
            }
            if (showObjects) {
                ModalBottomSheet(
                    onDismissRequest = {
                        model.invalidateModelStatusRefresh()
                        showObjects = false
                    },
                    sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                ) {
                    Column(
                        Modifier.fillMaxWidth()
                            .verticalScroll(rememberScrollState())
                            .padding(horizontal = 16.dp)
                            .padding(bottom = 24.dp)
                    ) {
                        Text("对象管理", style = MaterialTheme.typography.titleLarge)
                        Text(
                            "选择测试范围后下载模型；创建对象会自动检查运行环境。",
                            style = MaterialTheme.typography.bodySmall,
                            color = muted,
                        )
                        TextButton(
                            onClick = {
                                if (state.downloading) model.cancelDownload()
                                else model.downloadModels()
                            },
                            enabled = state.downloading || !state.setupBusy,
                        ) {
                            Text(if (state.downloading) "取消下载" else "下载所选模型")
                        }
                        Text(
                            state.status,
                            style = MaterialTheme.typography.bodySmall,
                            color = muted,
                        )
                        Spacer(Modifier.height(10.dp))
                        Surface(color = colors.surface, shape = RoundedCornerShape(24.dp)) {
                            Column(Modifier.padding(horizontal = 8.dp)) {
                                state.objects.forEachIndexed { index, row ->
                                    AtomicObjectRow(
                                        row = row,
                                        progress = state.modelProgress[row.key],
                                        busy = state.setupBusy,
                                        onSelected = { model.selectObject(row.key, it) },
                                        onCreate = { model.createObject(row.key) },
                                        onDestroy = { model.destroyObject(row.key) },
                                    )
                                    if (index < state.objects.lastIndex)
                                        HorizontalDivider(color = colors.outline.copy(alpha = .15f))
                                }
                            }
                        }
                        Text(
                            "模型就绪后仍需创建对象。原文播放需对应语言 TTS。",
                            style = MaterialTheme.typography.bodySmall,
                            color = muted,
                            modifier = Modifier.padding(top = 12.dp),
                        )
                    }
                }
            }
            if (showStatus) {
                AlertDialog(
                    onDismissRequest = { showStatus = false },
                    title = { Text("运行状态") },
                    text = {
                        Text(
                            "${state.status}\n\nChannel：${if (state.ready) "已就绪" else "未准备"}\n所选对象：${state.selectedReadyCount}/${state.selectedCount} 可用\n${state.synthesisProgressLabel}"
                        )
                    },
                    confirmButton = { TextButton(onClick = { showStatus = false }) { Text("关闭") } },
                )
            }
            state.error?.let { message ->
                AlertDialog(
                    onDismissRequest = model::dismissError,
                    title = { Text("提示") },
                    text = { Text(message) },
                    confirmButton = { TextButton(onClick = model::dismissError) { Text("知道了") } },
                )
            }
        } // AtomicWorkspaceTheme
    }
}

/** 原子工作区使用独立配色，复用 Material 控件与全局字体，避免动态主题影响能力状态的辨识。 */
@Composable
private fun AtomicWorkspaceTheme(content: @Composable () -> Unit) {
    val colors =
        if (isSystemInDarkTheme())
            darkColorScheme(
                primary = Color(0xFFA8C7FA),
                onPrimary = Color(0xFF072E6F),
                secondaryContainer = Color(0xFF293B53),
                onSecondaryContainer = Color(0xFFD3E3FD),
                background = Color(0xFF171B22),
                surface = Color(0xFF242932),
                onBackground = Color(0xFFE3E3E3),
                onSurface = Color(0xFFE3E3E3),
                onSurfaceVariant = Color(0xFFB8C1CE),
                outline = Color(0xFF737E8D),
            )
        else
            lightColorScheme(
                primary = Color(0xFF0B57D0),
                onPrimary = Color.White,
                secondaryContainer = Color(0xFFE3EDFC),
                onSecondaryContainer = Color(0xFF174EA6),
                background = Color(0xFFF2F6FC),
                surface = Color.White,
                onBackground = Color(0xFF202124),
                onSurface = Color(0xFF202124),
                onSurfaceVariant = Color(0xFF5C6570),
                outline = Color(0xFF747D89),
            )
    MaterialTheme(colorScheme = colors, typography = MaterialTheme.typography, content = content)
}

private fun atomicLanguageLabel(code: String): String {
    val locale = java.util.Locale.forLanguageTag(code)
    return when (locale.language) {
        "zh" -> "中文"
        "en" -> "English"
        else -> locale.getDisplayLanguage(locale).ifBlank { code.uppercase() }
    }
}

@Composable
private fun AtomicTextCardHeading(
    title: String, language: String, role: String, trailing: (@Composable () -> Unit)? = null,
) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(title, style = MaterialTheme.typography.labelLarge)
        Spacer(Modifier.width(6.dp))
        Text(
            language,
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.weight(1f),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (trailing != null) trailing()
        else Text(
            role,
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun AtomicStreamControl(stream: Boolean, busy: Boolean, onChanged: (Boolean) -> Unit) {
    Row(
        Modifier.heightIn(min = 48.dp)
            .testTag("atomic-stream-control")
            .toggleable(value = stream, enabled = !busy, role = Role.Checkbox, onValueChange = onChanged)
            .semantics { contentDescription = "流式合成" }
            .padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Checkbox(
            checked = stream,
            onCheckedChange = null,
            enabled = !busy,
            modifier = Modifier.size(24.dp).testTag("atomic-stream-icon"),
        )
        Text("流式 TTS", style = MaterialTheme.typography.labelSmall)
    }
}

private class AtomicDemoInputBounds {
    var rootPosition = Offset.Zero
    var text: Rect? = null
}

private suspend fun PointerInputScope.observeOutsideInputTaps(
    bounds: AtomicDemoInputBounds,
    onTapOutside: () -> Unit,
) {
    awaitEachGesture {
        // Initial observes child button taps too; nothing is consumed or replayed to the child.
        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        val textBounds = bounds.text ?: return@awaitEachGesture
        val startsOutside = !textBounds.contains(down.position + bounds.rootPosition)
        var dragged = false
        var multiplePointers = false
        var change = down
        do {
            val event = awaitPointerEvent(PointerEventPass.Initial)
            if (event.changes.size > 1) multiplePointers = true
            change = event.changes.firstOrNull { it.id == down.id } ?: return@awaitEachGesture
            if ((change.position - down.position).getDistance() > viewConfiguration.touchSlop)
                dragged = true
        } while (change.pressed)
        // Text selection and scrolling retain focus; only an outside tap dismisses the keyboard.
        if (startsOutside && !dragged && !multiplePointers) onTapOutside()
    }
}

@Composable
private fun AtomicSpeechActions(
    state: AtomicDemoViewState,
    source: Boolean,
    configured: Boolean,
    blue: Color,
    muted: Color,
    onPlay: () -> Unit,
    onStop: () -> Unit,
) {
    val language = if (source) state.sourceLanguage else state.targetLanguage
    val text = if (source) state.sourceText else state.translatedText
    val side = if (source) "原文" else "译文"
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        AtomicSpeechButton(
            if (source) "TTS 原文" else "TTS 播放",
            state.synthesisLoading(source),
            state.capabilityButtonEnabled(true) &&
                !state.setupBusy &&
                state.objectReady("TTS", language) &&
                text.isNotBlank(),
            configured,
            blue,
            muted,
            "播放$side",
            onPlay,
        )
        IconButton(
            onClick = onStop,
            enabled =
                state.synthesisSource == source &&
                    (state.synthesisUi.busy || state.synthesisTerminal != null),
            modifier = Modifier.size(48.dp).semantics { contentDescription = "停止${side}合成和播放" },
        ) {
            Icon(
                painterResource(R.drawable.ic_atomic_speaker_muted),
                contentDescription = null,
                modifier = Modifier.size(18.dp).testTag("atomic-tts-mute-$side"),
            )
        }
    }
}

@Composable
private fun AtomicSpeechButton(
    label: String,
    loading: Boolean,
    enabled: Boolean,
    configured: Boolean,
    blue: Color,
    muted: Color,
    accessibilityLabel: String,
    onClick: () -> Unit,
) {
    TextButton(
        onClick = onClick,
        enabled = enabled,
        contentPadding = PaddingValues(horizontal = 6.dp),
        modifier =
            Modifier.heightIn(min = 48.dp).semantics { contentDescription = accessibilityLabel },
    ) {
        if (loading)
            CircularProgressIndicator(
                Modifier.size(16.dp).testTag("atomic-tts-icon-$accessibilityLabel"),
                strokeWidth = 2.dp,
            )
        else
            Icon(
                painterResource(R.drawable.ic_atomic_speaker),
                contentDescription = null,
                tint = if (configured && enabled) blue else muted,
                modifier = Modifier.size(18.dp).testTag("atomic-tts-icon-$accessibilityLabel"),
            )
        Spacer(Modifier.width(8.dp))
        Text(
            if (loading) "合成中…" else label,
            modifier = Modifier.testTag("atomic-tts-label-$accessibilityLabel"),
            color = if (configured && enabled) blue else muted,
            style = MaterialTheme.typography.labelMedium,
        )
    }
}

private val AtomicStopIcon =
    ImageVector.Builder(
            name = "AtomicStop",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        )
        .apply {
            path(fill = SolidColor(Color.Black)) {
                moveTo(6f, 6f)
                lineTo(18f, 6f)
                lineTo(18f, 18f)
                lineTo(6f, 18f)
                close()
            }
        }
        .build()

private val AtomicCancelIcon =
    ImageVector.Builder(
            name = "AtomicCancel",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        )
        .apply {
            path(fill = SolidColor(Color.Black)) {
                moveTo(19f, 6.41f)
                lineTo(17.59f, 5f)
                lineTo(12f, 10.59f)
                lineTo(6.41f, 5f)
                lineTo(5f, 6.41f)
                lineTo(10.59f, 12f)
                lineTo(5f, 17.59f)
                lineTo(6.41f, 19f)
                lineTo(12f, 13.41f)
                lineTo(17.59f, 19f)
                lineTo(19f, 17.59f)
                lineTo(13.41f, 12f)
                close()
            }
        }
        .build()
