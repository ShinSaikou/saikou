package android.text;

import android.graphics.Paint;

public class TextPaint extends Paint {
    public int bgColor;
    public int baselineShift;
    public int linkColor;
    public float density = 1;

    public TextPaint() {
    }

    public TextPaint(int flags) {
        super(flags);
    }

    public TextPaint(Paint p) {
        super(p);
    }

    public void set(TextPaint tp) {
        super.set(tp);
        bgColor = tp.bgColor;
        baselineShift = tp.baselineShift;
        linkColor = tp.linkColor;
        density = tp.density;
    }
}
