package android.graphics.drawable;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.Rect;

public abstract class Drawable {
    private Rect bounds = new Rect();

    public abstract void draw(Canvas canvas);

    public abstract void setAlpha(int alpha);

    public abstract void setColorFilter(ColorFilter colorFilter);

    public abstract int getOpacity();

    public final Rect getBounds() {
        return bounds;
    }

    public void setBounds(Rect bounds) {
        setBounds(bounds.left, bounds.top, bounds.right, bounds.bottom);
    }

    public void setBounds(int left, int top, int right, int bottom) {
        bounds = new Rect(left, top, right, bottom);
        onBoundsChange(bounds);
    }

    protected void onBoundsChange(Rect bounds) {
    }

    public int getIntrinsicWidth() {
        return -1;
    }

    public int getIntrinsicHeight() {
        return -1;
    }

    public void invalidateSelf() {
    }
}
