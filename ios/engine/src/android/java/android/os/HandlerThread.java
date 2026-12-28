package android.os;

/** A thread with a {@link Looper}. */
public class HandlerThread extends Thread {
    private Looper looper;

    public HandlerThread(String name) {
        super(name);
        setDaemon(true);
    }

    public HandlerThread(String name, int priority) {
        this(name);
    }

    protected void onLooperPrepared() {
    }

    @Override
    public void run() {
        Looper.prepare();
        synchronized (this) {
            looper = Looper.myLooper();
            notifyAll();
        }
        onLooperPrepared();
        Looper.loop();
    }

    public synchronized Looper getLooper() {
        while (looper == null && getState() != State.TERMINATED) {
            if (getState() == State.NEW) return null;
            try {
                wait(100);
            } catch (InterruptedException e) {
                currentThread().interrupt();
                return looper;
            }
        }
        return looper;
    }

    public boolean quit() {
        Looper current = getLooper();
        if (current == null) return false;
        current.quit();
        return true;
    }

    public boolean quitSafely() {
        Looper current = getLooper();
        if (current == null) return false;
        current.quitSafely();
        return true;
    }
}
