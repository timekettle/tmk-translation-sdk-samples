package co.timekettle.translation.sample

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

/** Separate model readiness from object lifetime; actions remain reachable at large text sizes. */
@Composable
internal fun AtomicObjectRow(
    row: AtomicDemoObject,
    progress: AtomicModelProgress?,
    busy: Boolean,
    onSelected: (Boolean) -> Unit,
    onCreate: () -> Unit,
    onDestroy: () -> Unit,
) {
    val modelProgress = progress ?: AtomicModelProgress(AtomicModelPhase.NOT_CHECKED, null)
    val fontScale = LocalDensity.current.fontScale.coerceAtLeast(1f)
    // Six equal cells keep all column centers aligned. Narrow windows and larger text
    // expand this row independently so each interactive cell remains at least 48 dp.
    val minimumWidth = (6 * 48 * fontScale).dp
    BoxWithConstraints(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
        Row(
            Modifier.horizontalScroll(rememberScrollState())
                .width(maxWidth.coerceAtLeast(minimumWidth)),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                Modifier.weight(1f).testTag("atomic-object-cell-${row.key}-0"),
                contentAlignment = Alignment.Center,
            ) {
                Checkbox(
                    checked = row.selected,
                    onCheckedChange = onSelected,
                    enabled = !busy,
                    modifier =
                        Modifier.size(48.dp).semantics { contentDescription = "选择 ${row.label}" },
                )
            }
            Column(
                Modifier.weight(1f).testTag("atomic-object-info-${row.key}"),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    if (row.target.isEmpty()) "${row.capability}\n${row.source}"
                    else "${row.capability}\n${row.source}\n→ ${row.target}",
                    modifier = Modifier.fillMaxWidth(),
                    textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.labelMedium,
                )
                Text(
                    row.phase,
                    modifier = Modifier.fillMaxWidth(),
                    textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            TextButton(
                onClick = onCreate,
                enabled = !busy && row.phase !in listOf("创建中", "可用", "使用中"),
                modifier =
                    Modifier.weight(1f)
                        .testTag("atomic-object-cell-${row.key}-2")
                        .heightIn(min = 48.dp)
                        .semantics { contentDescription = "创建 ${row.label}" },
                contentPadding = PaddingValues(horizontal = 4.dp, vertical = 6.dp),
            ) {
                Text(
                    "创建\n对象",
                    modifier = Modifier.fillMaxWidth().semantics { text = AnnotatedString("创建对象") },
                    textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.labelMedium,
                )
            }
            TextButton(
                onClick = onDestroy,
                enabled = !busy && row.phase in listOf("可用", "使用中"),
                modifier =
                    Modifier.weight(1f)
                        .testTag("atomic-object-cell-${row.key}-3")
                        .heightIn(min = 48.dp)
                        .semantics { contentDescription = "销毁 ${row.label}" },
                contentPadding = PaddingValues(horizontal = 4.dp, vertical = 6.dp),
            ) {
                Text(
                    "销毁\n对象",
                    modifier = Modifier.fillMaxWidth().semantics { text = AnnotatedString("销毁对象") },
                    textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.labelMedium,
                )
            }
            Column(
                Modifier.weight(1f).testTag("atomic-model-status-${row.key}"),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    "模型下载\n状态",
                    modifier =
                        Modifier.fillMaxWidth().semantics { text = AnnotatedString("模型下载状态") },
                    textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Text(
                    modelProgress.phase.label,
                    modifier = Modifier.fillMaxWidth(),
                    textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.labelSmall,
                )
            }
            Box(
                Modifier.weight(1f).testTag("atomic-object-cell-${row.key}-5"),
                contentAlignment = Alignment.Center,
            ) {
                AtomicModelProgressIndicator(modelProgress, row.label)
            }
        }
    }
}
