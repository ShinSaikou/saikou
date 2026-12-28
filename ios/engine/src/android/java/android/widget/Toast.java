package android.widget;

import android.content.Context;
import com.shinsaikou.engine.Platform;

/** Shown by the app, in its own way. */
public class Toast {
    public static final int LENGTH_SHORT = 0;
    public static final int LENGTH_LONG = 1;

    private CharSequence text = "";
    private int duration;

    public Toast(Context context) {
    }

    public static Toast makeText(Context context, CharSequence text, int duration) {
        Toast toast = new Toast(context);
        toast.text = text;
        toast.duration = duration;
        return toast;
    }

    public void setText(CharSequence s) {
        text = s;
    }

    public void setDuration(int duration) {
        this.duration = duration;
    }

    public void setGravity(int gravity, int xOffset, int yOffset) {
    }

    public void show() {
        Platform.showMessage(String.valueOf(text), duration == LENGTH_LONG);
    }

    public void cancel() {
    }
}
