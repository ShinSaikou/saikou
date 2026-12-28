package logcat

import android.util.Log
import java.io.PrintWriter
import java.io.StringWriter

/** The logging calls the shared code makes, written to [Log]. */
enum class LogPriority(val priorityInt: Int) {
    VERBOSE(Log.VERBOSE),
    DEBUG(Log.DEBUG),
    INFO(Log.INFO),
    WARN(Log.WARN),
    ERROR(Log.ERROR),
    ASSERT(Log.ASSERT),
}

inline fun Any.logcat(priority: LogPriority = LogPriority.DEBUG, tag: String? = null, message: () -> String) {
    if (Log.isLoggable(tag, priority.priorityInt)) {
        Log.println(priority.priorityInt, tag ?: javaClass.simpleName, message())
    }
}

inline fun logcat(tag: String, priority: LogPriority = LogPriority.DEBUG, message: () -> String) {
    if (Log.isLoggable(tag, priority.priorityInt)) Log.println(priority.priorityInt, tag, message())
}

fun Throwable.asLog(): String = StringWriter(256).also { printStackTrace(PrintWriter(it)) }.toString()
