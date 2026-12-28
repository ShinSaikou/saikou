package android.graphics;

import com.shinsaikou.engine.Platform;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.util.Arrays;

public class BitmapFactory {
    public static class Options {
        public boolean inJustDecodeBounds;
        public boolean inMutable;
        public boolean inScaled = true;
        public boolean inPremultiplied = true;
        public int inSampleSize;
        public Bitmap inBitmap;
        public Bitmap.Config inPreferredConfig = Bitmap.Config.ARGB_8888;
        public Bitmap.Config outConfig;
        public int outWidth;
        public int outHeight;
        public String outMimeType;
    }

    public static Bitmap decodeByteArray(byte[] data, int offset, int length) {
        return decodeByteArray(data, offset, length, null);
    }

    public static Bitmap decodeByteArray(byte[] data, int offset, int length, Options opts) {
        if ((offset | length) < 0 || data.length < offset + length) throw new ArrayIndexOutOfBoundsException();
        return decode(offset == 0 && length == data.length ? data : Arrays.copyOfRange(data, offset, offset + length), opts);
    }

    public static Bitmap decodeStream(InputStream is) {
        return decodeStream(is, null, null);
    }

    public static Bitmap decodeStream(InputStream is, Rect outPadding, Options opts) {
        if (is == null) return null;
        try {
            return decode(is.readAllBytes(), opts);
        } catch (IOException e) {
            android.util.Log.e("BitmapFactory", "Unable to decode stream", e);
            return null;
        }
    }

    public static Bitmap decodeFile(String pathName) {
        return decodeFile(pathName, null);
    }

    public static Bitmap decodeFile(String pathName, Options opts) {
        try {
            return decode(Files.readAllBytes(new File(pathName).toPath()), opts);
        } catch (IOException e) {
            android.util.Log.e("BitmapFactory", "Unable to decode file", e);
            return null;
        }
    }

    private static Bitmap decode(byte[] data, Options opts) {
        int[] size = Platform.graphics.size(data);
        if (opts != null) {
            opts.outWidth = size == null ? -1 : size[0];
            opts.outHeight = size == null ? -1 : size[1];
            opts.outMimeType = size == null ? null : Platform.Graphics.TYPES[size[2]];
            opts.outConfig = size == null ? null : Bitmap.Config.ARGB_8888;
        }
        if (size == null || opts != null && opts.inJustDecodeBounds) return null;
        int sample = opts == null ? 1 : Math.max(1, Integer.highestOneBit(Math.max(1, opts.inSampleSize)));
        int width = Math.max(1, size[0] / sample);
        int height = Math.max(1, size[1] / sample);
        Bitmap bitmap = new Bitmap(width, height, Bitmap.Config.ARGB_8888, opts != null && opts.inMutable);
        bitmap.opaque = Platform.graphics.decode(data, width, height, bitmap.pixels);
        return bitmap;
    }
}
