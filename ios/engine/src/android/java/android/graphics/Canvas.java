package android.graphics;

import com.shinsaikou.engine.Platform;
import java.util.ArrayDeque;
import java.util.Deque;

/**
 * Draws on a {@link Bitmap}. Most sources only move squares of a page around, so an unscaled copy is
 * done here, row by row; anything else goes to the phone's own drawing.
 */
public class Canvas {
    private record State(Matrix matrix, int left, int top, int right, int bottom) {
    }

    private final Bitmap bitmap;
    private final Deque<State> saved = new ArrayDeque<>();
    private Matrix matrix = new Matrix();
    private int left;
    private int top;
    private int right;
    private int bottom;

    public Canvas(Bitmap bitmap) {
        bitmap.requireMutable();
        this.bitmap = bitmap;
        right = bitmap.width;
        bottom = bitmap.height;
    }

    public int getWidth() {
        return bitmap.width;
    }

    public int getHeight() {
        return bitmap.height;
    }

    public int save() {
        saved.push(new State(new Matrix(matrix), left, top, right, bottom));
        return saved.size();
    }

    public void restore() {
        if (saved.isEmpty()) throw new IllegalStateException("Underflow in restore - more restores than saves");
        State state = saved.pop();
        matrix = state.matrix;
        left = state.left;
        top = state.top;
        right = state.right;
        bottom = state.bottom;
    }

    public int getSaveCount() {
        return saved.size() + 1;
    }

    public void restoreToCount(int saveCount) {
        while (saved.size() >= Math.max(1, saveCount)) restore();
    }

    public void translate(float dx, float dy) {
        matrix.preTranslate(dx, dy);
    }

    public void scale(float sx, float sy) {
        matrix.preScale(sx, sy);
    }

    public final void scale(float sx, float sy, float px, float py) {
        matrix.preScale(sx, sy, px, py);
    }

    public void rotate(float degrees) {
        matrix.preRotate(degrees);
    }

    public final void rotate(float degrees, float px, float py) {
        matrix.preRotate(degrees, px, py);
    }

    public void concat(Matrix matrix) {
        this.matrix.preConcat(matrix);
    }

    public void setMatrix(Matrix matrix) {
        this.matrix = matrix == null ? new Matrix() : new Matrix(matrix);
    }

    public boolean clipRect(float left, float top, float right, float bottom) {
        float[] around = matrix.around(left, top, right, bottom);
        this.left = Math.max(this.left, Math.round(around[0]));
        this.top = Math.max(this.top, Math.round(around[1]));
        this.right = Math.min(this.right, Math.round(around[2]));
        this.bottom = Math.min(this.bottom, Math.round(around[3]));
        return this.left < this.right && this.top < this.bottom;
    }

    public boolean clipRect(int left, int top, int right, int bottom) {
        return clipRect((float) left, (float) top, (float) right, (float) bottom);
    }

    public boolean clipRect(Rect rect) {
        return clipRect(rect.left, rect.top, rect.right, rect.bottom);
    }

    public boolean clipRect(RectF rect) {
        return clipRect(rect.left, rect.top, rect.right, rect.bottom);
    }

    private boolean closed() {
        bitmap.requireLive();
        return left >= right || top >= bottom;
    }

    private int[] clip() {
        return new int[] {left, top, right, bottom};
    }

    public void drawColor(int color) {
        if (closed() || color >>> 24 == 0) return;
        if (color >>> 24 == 255) {
            bitmap.fill(left, top, right, bottom, color);
            if (left == 0 && top == 0 && right == bitmap.width && bottom == bitmap.height) bitmap.opaque = true;
            return;
        }
        Paint paint = new Paint();
        paint.setColor(color);
        Path path = new Path();
        path.addRect(left, top, right, bottom, Path.Direction.CW);
        Platform.graphics.drawPath(
            bitmap.pixels, bitmap.width, bitmap.height, new Matrix().values, clip(), path.steps(), paint.pen()
        );
    }

    public void drawARGB(int a, int r, int g, int b) {
        drawColor(Color.argb(a, r, g, b));
    }

    public void drawRGB(int r, int g, int b) {
        drawColor(Color.rgb(r, g, b));
    }

    public void drawBitmap(Bitmap bitmap, float left, float top, Paint paint) {
        draw(bitmap, 0, 0, bitmap.width, bitmap.height, left, top, left + bitmap.width, top + bitmap.height, paint);
    }

    public void drawBitmap(Bitmap bitmap, Rect src, Rect dst, Paint paint) {
        drawBitmap(bitmap, src, new RectF(dst), paint);
    }

    public void drawBitmap(Bitmap bitmap, Rect src, RectF dst, Paint paint) {
        Rect from = src == null ? new Rect(0, 0, bitmap.width, bitmap.height) : src;
        draw(bitmap, from.left, from.top, from.right, from.bottom, dst.left, dst.top, dst.right, dst.bottom, paint);
    }

    public void drawBitmap(Bitmap bitmap, Matrix matrix, Paint paint) {
        Matrix before = new Matrix(this.matrix);
        concat(matrix);
        drawBitmap(bitmap, 0, 0, paint);
        this.matrix = before;
    }

    private void draw(
        Bitmap source, int fromLeft, int fromTop, int fromRight, int fromBottom,
        float toLeft, float toTop, float toRight, float toBottom, Paint paint
    ) {
        source.requireLive();
        if (closed() || fromLeft >= fromRight || fromTop >= fromBottom || !(toLeft < toRight) || !(toTop < toBottom)) return;
        int alpha = paint == null ? 255 : paint.getAlpha();
        float x = toLeft + matrix.values[4];
        float y = toTop + matrix.values[5];
        if (source.opaque && alpha == 255 && matrix.onlyMoves() && x == Math.rint(x) && y == Math.rint(y)
            && toRight - toLeft == fromRight - fromLeft && toBottom - toTop == fromBottom - fromTop) {
            copy(source, fromLeft, fromTop, fromRight, fromBottom, (int) x - fromLeft, (int) y - fromTop);
            return;
        }
        // A rectangle that reaches past the image draws the part there is, where it would have been.
        float scaleX = (toRight - toLeft) / (fromRight - fromLeft);
        float scaleY = (toBottom - toTop) / (fromBottom - fromTop);
        int l = Math.max(0, fromLeft), t = Math.max(0, fromTop);
        int r = Math.min(source.width, fromRight), b = Math.min(source.height, fromBottom);
        if (l >= r || t >= b) return;
        float[] from = {l, t, r, b};
        float[] to = {
            toLeft + (l - fromLeft) * scaleX, toTop + (t - fromTop) * scaleY,
            toRight - (fromRight - r) * scaleX, toBottom - (fromBottom - b) * scaleY,
        };
        int[] pixels = source == bitmap ? source.pixels.clone() : source.pixels;
        Platform.graphics.drawImage(
            bitmap.pixels, bitmap.width, bitmap.height, matrix.values, clip(),
            pixels, source.width, source.height, from, to, alpha, paint != null && paint.isFilterBitmap()
        );
    }

    private void copy(Bitmap source, int fromLeft, int fromTop, int fromRight, int fromBottom, int dx, int dy) {
        int l = Math.max(Math.max(0, fromLeft), left - dx), r = Math.min(Math.min(source.width, fromRight), right - dx);
        int t = Math.max(Math.max(0, fromTop), top - dy), b = Math.min(Math.min(source.height, fromBottom), bottom - dy);
        if (l >= r || t >= b) return;
        // Bottom up when a bitmap is moved down over itself, so a row is read before it is replaced.
        boolean upwards = source == bitmap && dy > 0;
        for (int i = 0; i < b - t; i++) {
            int row = upwards ? b - 1 - i : t + i;
            System.arraycopy(source.pixels, row * source.width + l, bitmap.pixels, (row + dy) * bitmap.width + l + dx, r - l);
        }
        if (r - l == bitmap.width && b - t == bitmap.height) bitmap.opaque = true;
    }

    public void drawPath(Path path, Paint paint) {
        if (closed() || path.isEmpty()) return;
        Platform.graphics.drawPath(
            bitmap.pixels, bitmap.width, bitmap.height, matrix.values, clip(), path.steps(), paint.pen()
        );
    }

    public void drawLine(float startX, float startY, float stopX, float stopY, Paint paint) {
        Path path = new Path();
        path.moveTo(startX, startY);
        path.lineTo(stopX, stopY);
        Paint stroke = new Paint(paint);
        stroke.setStyle(Paint.Style.STROKE);
        drawPath(path, stroke);
    }

    public void drawRect(float left, float top, float right, float bottom, Paint paint) {
        Path path = new Path();
        path.addRect(left, top, right, bottom, Path.Direction.CW);
        drawPath(path, paint);
    }

    public void drawRect(Rect r, Paint paint) {
        drawRect(r.left, r.top, r.right, r.bottom, paint);
    }

    public void drawRect(RectF rect, Paint paint) {
        drawRect(rect.left, rect.top, rect.right, rect.bottom, paint);
    }

    public void drawRoundRect(RectF rect, float rx, float ry, Paint paint) {
        Path path = new Path();
        path.addRoundRect(rect, rx, ry, Path.Direction.CW);
        drawPath(path, paint);
    }

    public void drawRoundRect(float left, float top, float right, float bottom, float rx, float ry, Paint paint) {
        drawRoundRect(new RectF(left, top, right, bottom), rx, ry, paint);
    }

    public void drawOval(RectF oval, Paint paint) {
        Path path = new Path();
        path.addOval(oval, Path.Direction.CW);
        drawPath(path, paint);
    }

    public void drawCircle(float cx, float cy, float radius, Paint paint) {
        Path path = new Path();
        path.addCircle(cx, cy, radius, Path.Direction.CW);
        drawPath(path, paint);
    }

    public void drawText(String text, float x, float y, Paint paint) {
        if (closed() || text.isEmpty()) return;
        float shift = switch (paint.getTextAlign()) {
            case LEFT -> 0;
            case CENTER -> paint.measureText(text) / 2;
            case RIGHT -> paint.measureText(text);
        };
        Platform.graphics.drawText(
            bitmap.pixels, bitmap.width, bitmap.height, matrix.values, clip(), text, x - shift, y, paint.font(), paint.pen()
        );
    }

    public void drawText(String text, int start, int end, float x, float y, Paint paint) {
        drawText(text.substring(start, end), x, y, paint);
    }

    public void drawText(CharSequence text, int start, int end, float x, float y, Paint paint) {
        drawText(text.subSequence(start, end).toString(), x, y, paint);
    }
}
