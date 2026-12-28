package android.os;

import android.util.Log;

/**
 * Runs a thread's messages. The main looper is a thread of the engine's own: nothing an extension
 * posts there can hold up the app's screen.
 */
public final class Looper {
    private static final ThreadLocal<Looper> CURRENT = new ThreadLocal<>();
    private static Looper main;

    private final Thread thread = Thread.currentThread();
    private final MessageQueue queue = new MessageQueue();

    private Looper() {
    }

    public static void prepare() {
        if (CURRENT.get() != null) throw new RuntimeException("Only one Looper may be created per thread");
        CURRENT.set(new Looper());
    }

    public static synchronized Looper getMainLooper() {
        if (main != null) return main;
        Object ready = new Object();
        Thread thread = new Thread(null, () -> {
            prepare();
            synchronized (ready) {
                main = CURRENT.get();
                ready.notifyAll();
            }
            loop();
        }, "main", 2 << 20);
        thread.setDaemon(true);
        synchronized (ready) {
            thread.start();
            boolean interrupted = false;
            while (main == null) {
                try {
                    ready.wait();
                } catch (InterruptedException e) {
                    interrupted = true;
                }
            }
            if (interrupted) Thread.currentThread().interrupt();
        }
        return main;
    }

    public static Looper myLooper() {
        return CURRENT.get();
    }

    public static MessageQueue myQueue() {
        return myLooper().queue;
    }

    public static void loop() {
        Looper me = myLooper();
        if (me == null) throw new RuntimeException("No Looper; Looper.prepare() wasn't called on this thread.");
        Message message;
        while ((message = me.queue.next()) != null) {
            try {
                message.target.dispatchMessage(message);
            } catch (VirtualMachineError e) {
                throw e;
            } catch (Throwable e) {
                // On Android this would end the app. Here one extension's mistake must not take the
                // looper every other extension shares.
                Log.e("Looper", "Uncaught exception on " + me.thread.getName(), e);
            }
        }
    }

    public void quit() {
        queue.quit(false);
    }

    public void quitSafely() {
        queue.quit(true);
    }

    public Thread getThread() {
        return thread;
    }

    public MessageQueue getQueue() {
        return queue;
    }

    public boolean isCurrentThread() {
        return Thread.currentThread() == thread;
    }
}
