package android.graphics;

import java.util.Arrays;

public class Path {
    /** The steps, as {@link com.shinsaikou.engine.Platform.Graphics#drawPath} reads them. */
    private float[] steps = new float[64];
    private int size;
    private float startX;
    private float startY;
    private float x;
    private float y;

    public Path() {
    }

    public Path(Path src) {
        steps = src.steps.clone();
        size = src.size;
        startX = src.startX;
        startY = src.startY;
        x = src.x;
        y = src.y;
    }

    private void add(float... step) {
        if (size + step.length > steps.length) steps = Arrays.copyOf(steps, Math.max(steps.length * 2, size + step.length));
        System.arraycopy(step, 0, steps, size, step.length);
        size += step.length;
    }

    float[] steps() {
        return Arrays.copyOf(steps, size);
    }

    public void reset() {
        size = 0;
        startX = startY = x = y = 0;
    }

    public void rewind() {
        reset();
    }

    public boolean isEmpty() {
        return size == 0;
    }

    public void moveTo(float x, float y) {
        add(0, x, y);
        startX = this.x = x;
        startY = this.y = y;
    }

    private void begin() {
        if (size == 0) moveTo(0, 0);
    }

    public void lineTo(float x, float y) {
        begin();
        add(1, x, y);
        this.x = x;
        this.y = y;
    }

    public void quadTo(float x1, float y1, float x2, float y2) {
        begin();
        add(2, x1, y1, x2, y2);
        x = x2;
        y = y2;
    }

    public void cubicTo(float x1, float y1, float x2, float y2, float x3, float y3) {
        begin();
        add(3, x1, y1, x2, y2, x3, y3);
        x = x3;
        y = y3;
    }

    public void rMoveTo(float dx, float dy) {
        moveTo(x + dx, y + dy);
    }

    public void rLineTo(float dx, float dy) {
        lineTo(x + dx, y + dy);
    }

    public void close() {
        if (size == 0) return;
        add(4);
        x = startX;
        y = startY;
    }

    public void addRect(float left, float top, float right, float bottom, Direction dir) {
        moveTo(left, top);
        lineTo(right, top);
        lineTo(right, bottom);
        lineTo(left, bottom);
        close();
    }

    public void addRect(RectF rect, Direction dir) {
        addRect(rect.left, rect.top, rect.right, rect.bottom, dir);
    }

    public void addRoundRect(RectF rect, float rx, float ry, Direction dir) {
        float w = Math.min(rx, rect.width() / 2), h = Math.min(ry, rect.height() / 2);
        // How far a cubic's handles reach to pass for a quarter of a circle.
        float kx = w * 0.44771525f, ky = h * 0.44771525f;
        float l = rect.left, t = rect.top, r = rect.right, b = rect.bottom;
        moveTo(l + w, t);
        lineTo(r - w, t);
        cubicTo(r - kx, t, r, t + ky, r, t + h);
        lineTo(r, b - h);
        cubicTo(r, b - ky, r - kx, b, r - w, b);
        lineTo(l + w, b);
        cubicTo(l + kx, b, l, b - ky, l, b - h);
        lineTo(l, t + h);
        cubicTo(l, t + ky, l + kx, t, l + w, t);
        close();
    }

    public void addOval(RectF oval, Direction dir) {
        addRoundRect(oval, oval.width() / 2, oval.height() / 2, dir);
    }

    public void addCircle(float x, float y, float radius, Direction dir) {
        addOval(new RectF(x - radius, y - radius, x + radius, y + radius), dir);
    }

    public enum Direction { CW, CCW }
}
