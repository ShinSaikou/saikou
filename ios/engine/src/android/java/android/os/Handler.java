package android.os;

/** Posts work to a {@link Looper}. */
public class Handler {
    public interface Callback {
        boolean handleMessage(Message msg);
    }

    private final Looper looper;
    private final Callback callback;

    public Handler() {
        this(null, null);
    }

    public Handler(Callback callback) {
        this(null, callback);
    }

    public Handler(Looper looper) {
        this(looper, null);
    }

    public Handler(Looper looper, Callback callback) {
        this.looper = looper != null ? looper : Looper.myLooper();
        if (this.looper == null) {
            throw new RuntimeException("Can't create handler inside thread that has not called Looper.prepare()");
        }
        this.callback = callback;
    }

    public static Handler createAsync(Looper looper) {
        return new Handler(looper);
    }

    public static Handler createAsync(Looper looper, Callback callback) {
        return new Handler(looper, callback);
    }

    public void handleMessage(Message msg) {
    }

    public void dispatchMessage(Message msg) {
        if (msg.callback != null) msg.callback.run();
        else if (callback == null || !callback.handleMessage(msg)) handleMessage(msg);
    }

    public final Looper getLooper() {
        return looper;
    }

    public final Message obtainMessage() {
        return Message.obtain(this);
    }

    public final Message obtainMessage(int what) {
        return Message.obtain(this, what);
    }

    public final Message obtainMessage(int what, Object obj) {
        return Message.obtain(this, what, obj);
    }

    public final Message obtainMessage(int what, int arg1, int arg2, Object obj) {
        return Message.obtain(this, what, arg1, arg2, obj);
    }

    public final boolean post(Runnable r) {
        return postDelayed(r, 0);
    }

    public final boolean postDelayed(Runnable r, long delayMillis) {
        return sendMessageDelayed(Message.obtain(this, r), delayMillis);
    }

    public final boolean postDelayed(Runnable r, Object token, long delayMillis) {
        Message message = Message.obtain(this, r);
        message.obj = token;
        return sendMessageDelayed(message, delayMillis);
    }

    public final boolean postAtTime(Runnable r, long uptimeMillis) {
        return sendMessageAtTime(Message.obtain(this, r), uptimeMillis);
    }

    public final boolean postAtFrontOfQueue(Runnable r) {
        return sendMessageAtFrontOfQueue(Message.obtain(this, r));
    }

    public final boolean sendMessage(Message msg) {
        return sendMessageDelayed(msg, 0);
    }

    public final boolean sendEmptyMessage(int what) {
        return sendEmptyMessageDelayed(what, 0);
    }

    public final boolean sendEmptyMessageDelayed(int what, long delayMillis) {
        return sendMessageDelayed(obtainMessage(what), delayMillis);
    }

    public final boolean sendMessageDelayed(Message msg, long delayMillis) {
        return sendMessageAtTime(msg, SystemClock.uptimeMillis() + Math.max(0, delayMillis));
    }

    public boolean sendMessageAtTime(Message msg, long uptimeMillis) {
        msg.target = this;
        return looper.getQueue().enqueue(msg, uptimeMillis, false);
    }

    public final boolean sendMessageAtFrontOfQueue(Message msg) {
        msg.target = this;
        return looper.getQueue().enqueue(msg, 0, true);
    }

    public final void removeCallbacks(Runnable r) {
        looper.getQueue().remove(m -> m.target == this && m.callback == r);
    }

    public final void removeCallbacks(Runnable r, Object token) {
        looper.getQueue().remove(m -> m.target == this && m.callback == r && (token == null || m.obj == token));
    }

    public final void removeMessages(int what) {
        looper.getQueue().remove(m -> m.target == this && m.callback == null && m.what == what);
    }

    public final void removeCallbacksAndMessages(Object token) {
        looper.getQueue().remove(m -> m.target == this && (token == null || m.obj == token));
    }

    public final boolean hasMessages(int what) {
        return looper.getQueue().has(m -> m.target == this && m.callback == null && m.what == what);
    }

    public final boolean hasCallbacks(Runnable r) {
        return looper.getQueue().has(m -> m.target == this && m.callback == r);
    }
}
