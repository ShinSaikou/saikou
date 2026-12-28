package android.os;

public final class SystemClock {
    private static final long STARTED = System.nanoTime();

    private SystemClock() {
    }

    public static long uptimeMillis() {
        return elapsedRealtimeNanos() / 1_000_000;
    }

    public static long elapsedRealtime() {
        return elapsedRealtimeNanos() / 1_000_000;
    }

    /** Counted from an hour before the engine started, so "0" always lies well in the past. */
    public static long elapsedRealtimeNanos() {
        return System.nanoTime() - STARTED + 3_600_000_000_000L;
    }

    public static long currentThreadTimeMillis() {
        return uptimeMillis();
    }

    public static void sleep(long ms) {
        long end = uptimeMillis() + ms;
        boolean interrupted = false;
        for (long left = ms; left > 0; left = end - uptimeMillis()) {
            try {
                Thread.sleep(left);
            } catch (InterruptedException e) {
                interrupted = true;
            }
        }
        if (interrupted) Thread.currentThread().interrupt();
    }
}
