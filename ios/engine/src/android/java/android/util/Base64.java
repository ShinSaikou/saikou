package android.util;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;

/** Android's Base64: 76 characters a line unless told otherwise, and decoding that skips line breaks. */
public class Base64 {
    public static final int DEFAULT = 0;
    public static final int NO_PADDING = 1;
    public static final int NO_WRAP = 2;
    public static final int CRLF = 4;
    public static final int URL_SAFE = 8;
    public static final int NO_CLOSE = 16;

    private Base64() {
    }

    public static byte[] encode(byte[] input, int flags) {
        java.util.Base64.Encoder encoder =
            (flags & URL_SAFE) != 0 ? java.util.Base64.getUrlEncoder() : java.util.Base64.getEncoder();
        if ((flags & NO_PADDING) != 0) encoder = encoder.withoutPadding();
        byte[] flat = encoder.encode(input);
        if ((flags & NO_WRAP) != 0 || flat.length == 0) return flat;
        byte[] end = (flags & CRLF) != 0 ? new byte[] {'\r', '\n'} : new byte[] {'\n'};
        ByteArrayOutputStream lines = new ByteArrayOutputStream(flat.length + flat.length / 38 + 2);
        for (int from = 0; from < flat.length; from += 76) {
            lines.write(flat, from, Math.min(76, flat.length - from));
            lines.write(end, 0, end.length);
        }
        return lines.toByteArray();
    }

    public static byte[] encode(byte[] input, int offset, int len, int flags) {
        return encode(java.util.Arrays.copyOfRange(input, offset, offset + len), flags);
    }

    public static String encodeToString(byte[] input, int flags) {
        return new String(encode(input, flags), StandardCharsets.US_ASCII);
    }

    public static String encodeToString(byte[] input, int offset, int len, int flags) {
        return new String(encode(input, offset, len, flags), StandardCharsets.US_ASCII);
    }

    public static byte[] decode(String str, int flags) {
        return decode(str.getBytes(StandardCharsets.UTF_8), flags);
    }

    public static byte[] decode(byte[] input, int flags) {
        return decode(input, 0, input.length, flags);
    }

    public static byte[] decode(byte[] input, int offset, int len, int flags) {
        char plus = (flags & URL_SAFE) != 0 ? '-' : '+';
        char slash = (flags & URL_SAFE) != 0 ? '_' : '/';
        byte[] out = new byte[len / 4 * 3 + 3];
        int size = 0;
        int bits = 0;
        int held = 0;
        int pads = 0;
        for (int i = offset; i < offset + len; i++) {
            int c = input[i];
            int value;
            if (c >= 'A' && c <= 'Z') value = c - 'A';
            else if (c >= 'a' && c <= 'z') value = c - 'a' + 26;
            else if (c >= '0' && c <= '9') value = c - '0' + 52;
            else if (c == plus) value = 62;
            else if (c == slash) value = 63;
            else if (c == '\n' || c == '\r' || c == ' ' || c == '\t') continue;
            else if (c == '=' && held >= 2 && held + ++pads <= 4) continue;
            else throw new IllegalArgumentException("bad base-64");
            if (pads > 0) throw new IllegalArgumentException("bad base-64");
            bits = bits << 6 | value;
            if (++held == 4) {
                out[size++] = (byte) (bits >> 16);
                out[size++] = (byte) (bits >> 8);
                out[size++] = (byte) bits;
                held = 0;
                bits = 0;
            }
        }
        if (held == 1 || pads > 0 && held + pads != 4) throw new IllegalArgumentException("bad base-64");
        if (held >= 2) out[size++] = (byte) (bits >> (held == 2 ? 4 : 10));
        if (held == 3) out[size++] = (byte) (bits >> 2);
        return java.util.Arrays.copyOf(out, size);
    }
}
