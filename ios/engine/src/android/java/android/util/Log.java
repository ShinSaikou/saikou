package android.util;

import java.io.PrintWriter;
import java.io.StringWriter;

/** Goes to the process's error stream, which Xcode and Console show. */
public final class Log {
    public static final int VERBOSE = 2;
    public static final int DEBUG = 3;
    public static final int INFO = 4;
    public static final int WARN = 5;
    public static final int ERROR = 6;
    public static final int ASSERT = 7;

    private static final String LETTERS = "??VDIWEA";
    /** Debug lines quote addresses and answers, so they stay out unless someone is looking for them. */
    private static final int LOWEST = Boolean.getBoolean("saikou.engine.verbose") ? VERBOSE : INFO;

    private Log() {
    }

    public static boolean isLoggable(String tag, int level) {
        return level >= LOWEST;
    }

    public static int println(int priority, String tag, String msg) {
        if (priority < LOWEST) return 0;
        String line = LETTERS.charAt(Math.min(Math.max(priority, VERBOSE), ASSERT)) + "/" + tag + ": " + msg;
        System.err.println(line);
        return line.length();
    }

    private static int println(int priority, String tag, String msg, Throwable error) {
        return priority < LOWEST ? 0 : println(priority, tag, error == null ? msg : msg + "\n" + getStackTraceString(error));
    }

    public static int v(String tag, String msg) {
        return println(VERBOSE, tag, msg);
    }

    public static int v(String tag, String msg, Throwable tr) {
        return println(VERBOSE, tag, msg, tr);
    }

    public static int d(String tag, String msg) {
        return println(DEBUG, tag, msg);
    }

    public static int d(String tag, String msg, Throwable tr) {
        return println(DEBUG, tag, msg, tr);
    }

    public static int i(String tag, String msg) {
        return println(INFO, tag, msg);
    }

    public static int i(String tag, String msg, Throwable tr) {
        return println(INFO, tag, msg, tr);
    }

    public static int w(String tag, String msg) {
        return println(WARN, tag, msg);
    }

    public static int w(String tag, Throwable tr) {
        return println(WARN, tag, "", tr);
    }

    public static int w(String tag, String msg, Throwable tr) {
        return println(WARN, tag, msg, tr);
    }

    public static int e(String tag, String msg) {
        return println(ERROR, tag, msg);
    }

    public static int e(String tag, String msg, Throwable tr) {
        return println(ERROR, tag, msg, tr);
    }

    public static int wtf(String tag, String msg) {
        return println(ASSERT, tag, msg);
    }

    public static int wtf(String tag, String msg, Throwable tr) {
        return println(ASSERT, tag, msg, tr);
    }

    public static String getStackTraceString(Throwable tr) {
        if (tr == null) return "";
        StringWriter text = new StringWriter();
        tr.printStackTrace(new PrintWriter(text));
        return text.toString();
    }
}
