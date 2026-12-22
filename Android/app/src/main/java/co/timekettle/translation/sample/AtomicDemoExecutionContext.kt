package co.timekettle.translation.sample

import co.timekettle.translation.AtomicExecutionOwner
import co.timekettle.translation.TmkAtomicExecutionContext

import java.util.concurrent.Executors

/**
 * App-owned workers outlive pages so a dismissed page can still safely release native resources.
 */
internal object AtomicDemoExecutionContext : TmkAtomicExecutionContext {
    private val workers =
        AtomicExecutionOwner.entries.associateWith { owner ->
            Executors.newSingleThreadExecutor { task ->
                Thread(task, "demo-atomic-${owner.name.lowercase()}").apply { isDaemon = true }
            }
        }
    val preparation =
        Executors.newSingleThreadExecutor { task ->
            Thread(task, "demo-atomic-prepare").apply { isDaemon = true }
        }
    val capture =
        Executors.newSingleThreadExecutor { task ->
            Thread(task, "demo-atomic-capture").apply { isDaemon = true }
        }

    override fun execute(owner: AtomicExecutionOwner, work: Runnable) {
        workers.getValue(owner).execute(work)
    }
}
