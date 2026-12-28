package android.graphics;

/** A flat transform: scale, turn, shear and move. */
public class Matrix {
    /** a b c d tx ty, as in {@link com.shinsaikou.engine.Platform.Graphics}. */
    final float[] values = {1, 0, 0, 1, 0, 0};

    public Matrix() {
    }

    public Matrix(Matrix src) {
        set(src);
    }

    public void set(Matrix src) {
        System.arraycopy(src.values, 0, values, 0, 6);
    }

    public void reset() {
        put(1, 0, 0, 1, 0, 0);
    }

    public boolean isIdentity() {
        return values[0] == 1 && values[1] == 0 && values[2] == 0 && values[3] == 1 && values[4] == 0 && values[5] == 0;
    }

    private void put(float a, float b, float c, float d, float tx, float ty) {
        values[0] = a;
        values[1] = b;
        values[2] = c;
        values[3] = d;
        values[4] = tx;
        values[5] = ty;
    }

    /** This transform after {@code other}: a point goes through {@code other} first. */
    public boolean preConcat(Matrix other) {
        product(values.clone(), other.values);
        return true;
    }

    public boolean postConcat(Matrix other) {
        product(other.values, values.clone());
        return true;
    }

    private void product(float[] m, float[] n) {
        put(
            m[0] * n[0] + m[2] * n[1], m[1] * n[0] + m[3] * n[1],
            m[0] * n[2] + m[2] * n[3], m[1] * n[2] + m[3] * n[3],
            m[0] * n[4] + m[2] * n[5] + m[4], m[1] * n[4] + m[3] * n[5] + m[5]
        );
    }

    private static Matrix of(float a, float b, float c, float d, float tx, float ty) {
        Matrix matrix = new Matrix();
        matrix.put(a, b, c, d, tx, ty);
        return matrix;
    }

    private static Matrix scaling(float sx, float sy, float px, float py) {
        return of(sx, 0, 0, sy, px - sx * px, py - sy * py);
    }

    private static Matrix turning(float degrees, float px, float py) {
        double angle = Math.toRadians(degrees);
        float sin = degrees % 180 == 0 ? 0 : (float) Math.sin(angle);
        float cos = degrees % 180 != 0 && degrees % 90 == 0 ? 0 : (float) Math.cos(angle);
        return of(cos, sin, -sin, cos, px - cos * px + sin * py, py - sin * px - cos * py);
    }

    public void setTranslate(float dx, float dy) {
        put(1, 0, 0, 1, dx, dy);
    }

    public void setScale(float sx, float sy) {
        put(sx, 0, 0, sy, 0, 0);
    }

    public void setScale(float sx, float sy, float px, float py) {
        set(scaling(sx, sy, px, py));
    }

    public void setRotate(float degrees) {
        set(turning(degrees, 0, 0));
    }

    public void setRotate(float degrees, float px, float py) {
        set(turning(degrees, px, py));
    }

    public boolean preTranslate(float dx, float dy) {
        return preConcat(of(1, 0, 0, 1, dx, dy));
    }

    public boolean preScale(float sx, float sy) {
        return preConcat(scaling(sx, sy, 0, 0));
    }

    public boolean preScale(float sx, float sy, float px, float py) {
        return preConcat(scaling(sx, sy, px, py));
    }

    public boolean preRotate(float degrees) {
        return preConcat(turning(degrees, 0, 0));
    }

    public boolean preRotate(float degrees, float px, float py) {
        return preConcat(turning(degrees, px, py));
    }

    public boolean postTranslate(float dx, float dy) {
        return postConcat(of(1, 0, 0, 1, dx, dy));
    }

    public boolean postScale(float sx, float sy) {
        return postConcat(scaling(sx, sy, 0, 0));
    }

    public boolean postScale(float sx, float sy, float px, float py) {
        return postConcat(scaling(sx, sy, px, py));
    }

    public boolean postRotate(float degrees) {
        return postConcat(turning(degrees, 0, 0));
    }

    public boolean postRotate(float degrees, float px, float py) {
        return postConcat(turning(degrees, px, py));
    }

    /** The smallest upright rectangle around {@code rect} after the transform. */
    float[] around(float left, float top, float right, float bottom) {
        float x1 = values[0] * left + values[4], x2 = values[0] * right + values[4];
        float x3 = values[2] * top, x4 = values[2] * bottom;
        float y1 = values[1] * left + values[5], y2 = values[1] * right + values[5];
        float y3 = values[3] * top, y4 = values[3] * bottom;
        return new float[] {
            Math.min(x1, x2) + Math.min(x3, x4), Math.min(y1, y2) + Math.min(y3, y4),
            Math.max(x1, x2) + Math.max(x3, x4), Math.max(y1, y2) + Math.max(y3, y4),
        };
    }

    boolean onlyMoves() {
        return values[0] == 1 && values[1] == 0 && values[2] == 0 && values[3] == 1;
    }
}
