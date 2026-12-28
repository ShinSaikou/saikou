package com.shinsaikou.engine;

import android.webkit.CookieManager;
import java.io.File;

/** What the Android layer asks of the engine and of the phone. Set once, before anything runs. */
public final class Platform {
    private Platform() {
    }

    public static volatile Messages messages = (text, isLong) -> android.util.Log.i("Toast", text);
    public static volatile ClassPaths classPaths = path -> new File[] {new File(path)};
    public static volatile CookieManager cookies;
    public static volatile Graphics graphics;
    public static volatile Scripts scripts;
    public static volatile String userAgent = "";

    public static void showMessage(String text, boolean isLong) {
        messages.show(text, isLong);
    }

    public interface Messages {
        void show(String text, boolean isLong);
    }

    public interface ClassPaths {
        /** The jars that hold the classes and files of the extension at {@code path}. */
        File[] of(String path);
    }

    public interface Scripts {
        Script open();
    }

    public interface Script {
        Object evaluate(String script, String fileName);

        void close();
    }

    /**
     * Drawing. A picture is an array of premultiplied ARGB pixels, one row after the other, and
     * colours are plain ARGB. A matrix is {@code a b c d tx ty}, as in x' = ax + cy + tx and
     * y' = bx + dy + ty. A clip is {@code left top right bottom} in the picture's own pixels.
     */
    public interface Graphics {
        int JPEG = 0;
        int PNG = 1;
        int WEBP = 2;

        /** Width, height and the index of the type in {@link #TYPES}; null when it is no image. */
        int[] size(byte[] data);

        String[] TYPES = {null, "image/jpeg", "image/png", "image/webp", "image/gif", "image/avif", "image/heic", "image/jxl"};

        /** Fills {@code pixels} with the image at the given size, and returns whether it is opaque. */
        boolean decode(byte[] data, int width, int height, int[] pixels);

        byte[] encode(int[] pixels, int width, int height, int format, int quality);

        void drawImage(
            int[] target, int width, int height, float[] matrix, int[] clip,
            int[] source, int sourceWidth, int sourceHeight, float[] from, float[] to, int alpha, boolean smooth
        );

        /** {@code path}: 0 x y moves, 1 x y draws a line, 2 cx cy x y a curve, 3 ax ay bx by x y a cubic, 4 closes. */
        void drawPath(int[] target, int width, int height, float[] matrix, int[] clip, float[] path, Pen pen);

        void drawText(
            int[] target, int width, int height, float[] matrix, int[] clip,
            String text, float x, float y, Font font, Pen pen
        );

        /** How far each character moves the pen; the second half of a pair moves it nothing. */
        float[] advances(String text, Font font);

        /** Ascent, descent and leading, all positive, for this size. */
        float[] metrics(Font font);

        boolean hasGlyph(String text, Font font);
    }

    /** {@code file} is a font on disk, or null for the system's {@code family}. */
    public record Font(String file, String family, boolean bold, boolean italic, float size, float spacing, float widen) {
    }

    /** {@code style}: 0 fills, 1 strokes, 2 does both. */
    public record Pen(int color, int style, float width, int cap, int join, float miter, boolean smooth) {
    }
}
