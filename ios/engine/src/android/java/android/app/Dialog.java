package android.app;

import android.content.Context;
import android.content.DialogInterface;
import android.view.View;
import android.view.Window;

/** Extensions can't put a window over the app, so a dialog closes as soon as it is shown. */
public class Dialog implements DialogInterface {
    private final Context context;
    private final Window window = new Window();
    private OnDismissListener onDismiss;

    public Dialog(Context context) {
        this(context, 0);
    }

    public Dialog(Context context, int themeResId) {
        this.context = context;
    }

    public final Context getContext() {
        return context;
    }

    public Window getWindow() {
        return window;
    }

    public void setContentView(View view) {
    }

    public void setTitle(CharSequence title) {
    }

    public void setCancelable(boolean flag) {
    }

    public void setCanceledOnTouchOutside(boolean cancel) {
    }

    public void setOnDismissListener(OnDismissListener listener) {
        onDismiss = listener;
    }

    public void setOnCancelListener(OnCancelListener listener) {
    }

    public void setOnShowListener(OnShowListener listener) {
    }

    public boolean isShowing() {
        return false;
    }

    public void show() {
        android.util.Log.w("Dialog", "An extension tried to show a dialog, which this app has no place for");
        if (onDismiss != null) onDismiss.onDismiss(this);
    }

    @Override
    public void cancel() {
    }

    @Override
    public void dismiss() {
    }
}
