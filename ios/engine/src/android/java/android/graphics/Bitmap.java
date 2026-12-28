package android.graphics;

import com.shinsaikou.engine.Platform;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.Buffer;
import java.nio.ByteBuffer;
import java.nio.IntBuffer;
import java.util.Arrays;

/** A picture, held as premultiplied ARGB pixels whatever its config says. */
public final class Bitmap {
    public enum Config { ALPHA_8, RGB_565, ARGB_4444, ARGB_8888, RGBA_F16, HARDWARE, RGBA_1010102 }

    public enum CompressFormat { JPEG, PNG, WEBP, WEBP_LOSSY, WEBP_LOSSLESS }

    final int width;
    final int height;
    private final Config config;
    private final boolean mutable;
    int[] pixels;

    /** Known to have no see-through pixel, so a copy of it needs no blending. */
    boolean opaque;

    Bitmap(int width, int height, Config config, boolean mutable) {
        if (width <= 0 || height <= 0) throw new IllegalArgumentException("width and height must be > 0");
        this.width = width;
        this.height = height;
        this.config = config == null ? Config.ARGB_8888 : config;
        this.mutable = mutable;
        pixels = new int[Math.multiplyExact(width, height)];
    }

    public static Bitmap createBitmap(int width, int height, Config config) {
        return new Bitmap(width, height, config, true);
    }

    public static Bitmap createBitmap(int width, int height, Config config, boolean hasAlpha) {
        return new Bitmap(width, height, config, true);
    }

    public static Bitmap createBitmap(int[] colors, int width, int height, Config config) {
        Bitmap bitmap = new Bitmap(width, height, config, false);
        bitmap.put(colors, 0, width, 0, 0, width, height);
        return bitmap;
    }

    public static Bitmap createBitmap(Bitmap source) {
        return createBitmap(source, 0, 0, source.width, source.height);
    }

    public static Bitmap createBitmap(Bitmap source, int x, int y, int width, int height) {
        source.requireInside(x, y, width, height);
        Bitmap bitmap = new Bitmap(width, height, source.config, true);
        for (int row = 0; row < height; row++) {
            System.arraycopy(source.pixels, (y + row) * source.width + x, bitmap.pixels, row * width, width);
        }
        bitmap.opaque = source.opaque;
        return bitmap;
    }

    public static Bitmap createBitmap(Bitmap source, int x, int y, int width, int height, Matrix m, boolean filter) {
        if (m == null || m.isIdentity()) return createBitmap(source, x, y, width, height);
        float[] around = m.around(0, 0, width, height);
        Bitmap bitmap = new Bitmap(
            Math.round(around[2] - around[0]), Math.round(around[3] - around[1]), source.config, true
        );
        Canvas canvas = new Canvas(bitmap);
        canvas.translate(-around[0], -around[1]);
        canvas.concat(m);
        Paint paint = new Paint(filter ? Paint.FILTER_BITMAP_FLAG : 0);
        canvas.drawBitmap(source, new Rect(x, y, x + width, y + height), new Rect(0, 0, width, height), paint);
        return bitmap;
    }

    public static Bitmap createScaledBitmap(Bitmap src, int dstWidth, int dstHeight, boolean filter) {
        if (dstWidth == src.width && dstHeight == src.height) return src;
        Matrix m = new Matrix();
        m.setScale(dstWidth / (float) src.width, dstHeight / (float) src.height);
        return createBitmap(src, 0, 0, src.width, src.height, m, filter);
    }

    private void requireInside(int x, int y, int width, int height) {
        requireLive();
        if (x < 0 || y < 0 || width < 0 || height < 0) throw new IllegalArgumentException("x, y, width and height must be >= 0");
        if (x + width > this.width) throw new IllegalArgumentException("x + width must be <= bitmap.width()");
        if (y + height > this.height) throw new IllegalArgumentException("y + height must be <= bitmap.height()");
    }

    void requireLive() {
        if (pixels == null) throw new IllegalStateException("Can't use a recycled bitmap");
    }

    void requireMutable() {
        requireLive();
        if (!mutable) throw new IllegalStateException("Immutable bitmap passed to Canvas constructor");
    }

    public int getWidth() {
        return width;
    }

    public int getHeight() {
        return height;
    }

    public Config getConfig() {
        return config;
    }

    public boolean isMutable() {
        return mutable;
    }

    public boolean hasAlpha() {
        return !opaque;
    }

    public void setHasAlpha(boolean hasAlpha) {
    }

    public int getRowBytes() {
        return width * 4;
    }

    public int getByteCount() {
        return width * height * 4;
    }

    public int getAllocationByteCount() {
        return getByteCount();
    }

    public void prepareToDraw() {
    }

    /** Lets go of the pixels at once: a chapter's pages are too big to leave to the collector. */
    public void recycle() {
        pixels = null;
    }

    public boolean isRecycled() {
        return pixels == null;
    }

    public Bitmap copy(Config config, boolean isMutable) {
        requireLive();
        Bitmap bitmap = new Bitmap(width, height, config, isMutable);
        System.arraycopy(pixels, 0, bitmap.pixels, 0, pixels.length);
        bitmap.opaque = opaque;
        return bitmap;
    }

    public void eraseColor(int color) {
        requireMutable();
        fill(0, 0, width, height, Color.premultiply(color));
        opaque = color >>> 24 == 255;
    }

    /** One row by hand and the rest as copies of it, which costs the interpreter far less. */
    void fill(int left, int top, int right, int bottom, int pixel) {
        if (left >= right || top >= bottom) return;
        int first = top * width + left;
        Arrays.fill(pixels, first, first + right - left, pixel);
        for (int y = top + 1; y < bottom; y++) System.arraycopy(pixels, first, pixels, y * width + left, right - left);
    }

    public int getPixel(int x, int y) {
        requireInside(x, y, 1, 1);
        return Color.unpremultiply(pixels[y * width + x]);
    }

    public void setPixel(int x, int y, int color) {
        requireMutable();
        requireInside(x, y, 1, 1);
        pixels[y * width + x] = Color.premultiply(color);
        opaque &= color >>> 24 == 255;
    }

    public void getPixels(int[] pixels, int offset, int stride, int x, int y, int width, int height) {
        requireInside(x, y, width, height);
        for (int row = 0; row < height; row++) {
            int from = (y + row) * this.width + x;
            int to = offset + row * stride;
            System.arraycopy(this.pixels, from, pixels, to, width);
            if (!opaque) for (int i = to; i < to + width; i++) pixels[i] = Color.unpremultiply(pixels[i]);
        }
    }

    public void setPixels(int[] pixels, int offset, int stride, int x, int y, int width, int height) {
        requireMutable();
        requireInside(x, y, width, height);
        put(pixels, offset, stride, x, y, width, height);
    }

    private void put(int[] colors, int offset, int stride, int x, int y, int width, int height) {
        boolean solid = true;
        for (int row = 0; row < height; row++) {
            int from = offset + row * stride;
            int to = (y + row) * this.width + x;
            for (int i = 0; i < width; i++) {
                int color = colors[from + i];
                solid &= color >>> 24 == 255;
                pixels[to + i] = Color.premultiply(color);
            }
        }
        opaque = solid && (opaque || width == this.width && height == this.height);
    }

    /** The bytes of a buffer are red, green, blue and alpha, in that order. */
    public void copyPixelsFromBuffer(Buffer src) {
        requireMutable();
        if (src instanceof ByteBuffer bytes) {
            IntBuffer ints = bytes.order(java.nio.ByteOrder.BIG_ENDIAN).asIntBuffer();
            if (ints.remaining() < pixels.length) throw new RuntimeException("Buffer not large enough for pixels");
            ints.get(pixels);
            bytes.position(bytes.position() + pixels.length * 4);
            for (int i = 0; i < pixels.length; i++) pixels[i] = Integer.rotateRight(pixels[i], 8);
        } else if (src instanceof IntBuffer ints) {
            if (ints.remaining() < pixels.length) throw new RuntimeException("Buffer not large enough for pixels");
            ints.get(pixels);
            for (int i = 0; i < pixels.length; i++) {
                int p = pixels[i];
                pixels[i] = p & 0xFF00FF00 | (p & 0xFF) << 16 | p >> 16 & 0xFF;
            }
        } else {
            throw new RuntimeException("unsupported Buffer subclass");
        }
        opaque = false;
    }

    public void copyPixelsToBuffer(Buffer dst) {
        requireLive();
        if (!(dst instanceof ByteBuffer bytes)) throw new RuntimeException("unsupported Buffer subclass");
        for (int pixel : pixels) {
            bytes.put((byte) (pixel >> 16)).put((byte) (pixel >> 8)).put((byte) pixel).put((byte) (pixel >>> 24));
        }
    }

    /**
     * iOS writes JPEG and PNG. A WebP is asked for to save room in the cache, so it becomes the one
     * of the two that keeps the picture whole: PNG when something shows through it, JPEG otherwise.
     */
    public boolean compress(CompressFormat format, int quality, OutputStream stream) {
        requireLive();
        if (quality < 0 || quality > 100) throw new IllegalArgumentException("quality must be 0..100");
        int kind = switch (format) {
            case JPEG -> Platform.Graphics.JPEG;
            case PNG, WEBP_LOSSLESS -> Platform.Graphics.PNG;
            case WEBP, WEBP_LOSSY -> Platform.Graphics.WEBP;
        };
        byte[] data = Platform.graphics.encode(pixels, width, height, kind, quality);
        if (data == null) return false;
        try {
            stream.write(data);
            return true;
        } catch (IOException e) {
            return false;
        }
    }
}
