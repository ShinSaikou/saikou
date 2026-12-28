package android.view;

import android.graphics.drawable.Drawable;

public class Window {
    private WindowManager.LayoutParams attributes = new WindowManager.LayoutParams();

    public WindowManager.LayoutParams getAttributes() {
        return attributes;
    }

    public void setAttributes(WindowManager.LayoutParams a) {
        attributes = a;
    }

    public void setLayout(int width, int height) {
    }

    public void setGravity(int gravity) {
    }

    public void setDimAmount(float amount) {
    }

    public void setBackgroundDrawable(Drawable drawable) {
    }

    public void addFlags(int flags) {
    }

    public void clearFlags(int flags) {
    }

    public void setType(int type) {
    }
}
