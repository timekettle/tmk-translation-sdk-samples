package co.timekettle.translation.sample

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp

/** Shared object-row progress presentation; unknown totals never imply zero or completion. */
@Composable
internal fun AtomicModelProgressIndicator(
    progress: AtomicModelProgress,
    label: String,
    modifier: Modifier = Modifier,
) {
    val size = (40 * LocalDensity.current.fontScale.coerceAtLeast(1f)).dp
    Box(
        modifier.size(size).clearAndSetSemantics {
            contentDescription = "$label 模型进度"
            stateDescription = "${progress.phase.label} · ${progress.percentage}"
            progressBarRangeInfo =
                progress.fraction?.let { ProgressBarRangeInfo(it, 0f..1f) }
                    ?: ProgressBarRangeInfo.Indeterminate
        },
        contentAlignment = Alignment.Center,
    ) {
        if (progress.fraction == null && progress.active) {
            CircularProgressIndicator(Modifier.size(size), strokeWidth = 3.dp)
        } else {
            CircularProgressIndicator(
                progress = { progress.fraction ?: 0f },
                modifier = Modifier.size(size),
                strokeWidth = 3.dp,
            )
        }
        Text(progress.percentage, style = MaterialTheme.typography.labelSmall)
    }
}
