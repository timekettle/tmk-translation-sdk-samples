package co.timekettle.translation.sample

import co.timekettle.translation.model.TmkOfflineCapabilityScope
import co.timekettle.translation.model.TmkOfflineLanguagePair
import co.timekettle.translation.offlinemodel.TmkOfflineModelPackageInfo
import co.timekettle.translation.offlinemodel.TmkOfflineModelPackageState

internal fun atomicScope(rows: List<AtomicDemoObject>): TmkOfflineCapabilityScope {
    require(rows.isNotEmpty()) { "请至少选择一个能力对象" }
    return TmkOfflineCapabilityScope(
        rows.filter { it.capability == "ASR" }.map { it.source }.toSet(),
        rows
            .filter { it.capability == "MT" }
            .map { TmkOfflineLanguagePair(it.source, it.target) }
            .toSet(),
        rows.filter { it.capability == "TTS" }.map { it.source }.toSet(),
    )
}

internal enum class AtomicModelPhase(val label: String) {
    NOT_CHECKED("未检查"),
    PENDING("待下载"),
    DOWNLOADING("下载中"),
    UNZIPPING("解压中"),
    READY("模型就绪"),
    FAILED("下载失败，可重试"),
    CANCELLED("已取消，可重试"),
}

internal data class AtomicModelProgress(val phase: AtomicModelPhase, val fraction: Float?) {
    val percentage: String
        get() = fraction?.let { "${(it * 100).toInt()}%" } ?: "—%"

    val active
        get() = phase == AtomicModelPhase.DOWNLOADING || phase == AtomicModelPhase.UNZIPPING
}

/** Per-operation mapping from SDK-resolved package keys. No filename or language assumptions. */
internal class AtomicDemoModelProgressMapper(
    private val rows: Map<String, List<TmkOfflineModelPackageInfo>>
) {
    private val latest = rows.values.flatten().associateBy { it.packageKey }.toMutableMap()

    fun merge(packages: List<TmkOfflineModelPackageInfo>) {
        packages.forEach { info ->
            // Parallel downloads can post an older full snapshot after READY. Readiness absorbs it
            // within this operation; a retry creates a fresh mapper from disk.
            if (
                info.packageKey in latest &&
                    latest[info.packageKey]?.state != TmkOfflineModelPackageState.READY
            ) {
                latest[info.packageKey] = info
            }
        }
    }

    fun finish(keys: Set<String>, phase: AtomicModelPhase) {
        val terminal =
            if (phase == AtomicModelPhase.CANCELLED) TmkOfflineModelPackageState.CANCELLED
            else TmkOfflineModelPackageState.FAILED
        keys.forEach { key ->
            latest[key]
                ?.takeIf { it.state != TmkOfflineModelPackageState.READY }
                ?.let { latest[key] = it.copy(state = terminal) }
        }
    }

    fun progress(): Map<String, AtomicModelProgress> =
        rows.mapValues { (_, packages) -> aggregate(packages.mapNotNull { latest[it.packageKey] }) }

    companion object {
        fun aggregate(packages: List<TmkOfflineModelPackageInfo>): AtomicModelProgress {
            val states = packages.map { it.state }
            val phase =
                when {
                    packages.isEmpty() -> AtomicModelPhase.NOT_CHECKED
                    states.all { it == TmkOfflineModelPackageState.READY } -> AtomicModelPhase.READY
                    TmkOfflineModelPackageState.FAILED in states -> AtomicModelPhase.FAILED
                    TmkOfflineModelPackageState.CANCELLED in states -> AtomicModelPhase.CANCELLED
                    TmkOfflineModelPackageState.DOWNLOADING in states ->
                        AtomicModelPhase.DOWNLOADING
                    TmkOfflineModelPackageState.UNZIPPING in states -> AtomicModelPhase.UNZIPPING
                    else -> AtomicModelPhase.PENDING
                }
            val fraction =
                when (phase) {
                    AtomicModelPhase.READY -> 1f
                    AtomicModelPhase.UNZIPPING ->
                        packages
                            .map {
                                when (it.state) {
                                    TmkOfflineModelPackageState.READY -> 1.0
                                    TmkOfflineModelPackageState.UNZIPPING ->
                                        it.unzipProgress
                                            .takeIf(Double::isFinite)
                                            ?.coerceIn(0.0, 1.0) ?: 0.0
                                    else -> 0.0
                                }
                            }
                            .average()
                            .toFloat()
                            .coerceIn(0f, .99f)
                    else -> {
                        if (
                            packages.isEmpty() ||
                                packages.any {
                                    it.state != TmkOfflineModelPackageState.READY &&
                                        it.totalBytes <= 0
                                }
                        )
                            null
                        else {
                            val known = packages.filter { it.totalBytes > 0 }
                            val total = known.sumOf { it.totalBytes.toDouble() }
                            if (total <= 0) null
                            else
                                (known.sumOf {
                                        if (it.state == TmkOfflineModelPackageState.READY)
                                            it.totalBytes.toDouble()
                                        else
                                            it.downloadedBytes.coerceIn(0, it.totalBytes).toDouble()
                                    } / total)
                                    .toFloat()
                                    .coerceIn(0f, .99f)
                        }
                    }
                }
            return AtomicModelProgress(phase, fraction)
        }
    }
}
