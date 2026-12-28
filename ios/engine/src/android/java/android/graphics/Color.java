package android.graphics;

public class Color {
    public static final int BLACK = 0xFF000000;
    public static final int DKGRAY = 0xFF444444;
    public static final int GRAY = 0xFF888888;
    public static final int LTGRAY = 0xFFCCCCCC;
    public static final int WHITE = 0xFFFFFFFF;
    public static final int RED = 0xFFFF0000;
    public static final int GREEN = 0xFF00FF00;
    public static final int BLUE = 0xFF0000FF;
    public static final int YELLOW = 0xFFFFFF00;
    public static final int CYAN = 0xFF00FFFF;
    public static final int MAGENTA = 0xFFFF00FF;
    public static final int TRANSPARENT = 0;

    public static int alpha(int color) {
        return color >>> 24;
    }

    public static int red(int color) {
        return color >> 16 & 0xFF;
    }

    public static int green(int color) {
        return color >> 8 & 0xFF;
    }

    public static int blue(int color) {
        return color & 0xFF;
    }

    public static int rgb(int red, int green, int blue) {
        return argb(255, red, green, blue);
    }

    public static int argb(int alpha, int red, int green, int blue) {
        return alpha << 24 | red << 16 | green << 8 | blue;
    }

    public static int parseColor(String colorString) {
        if (colorString.startsWith("#") && (colorString.length() == 7 || colorString.length() == 9)) {
            long color = Long.parseLong(colorString.substring(1), 16);
            return (int) (colorString.length() == 7 ? color | 0xFF000000L : color);
        }
        return switch (colorString.toLowerCase(java.util.Locale.ROOT)) {
            case "black" -> BLACK;
            case "darkgray", "darkgrey" -> DKGRAY;
            case "gray", "grey" -> GRAY;
            case "lightgray", "lightgrey" -> LTGRAY;
            case "white" -> WHITE;
            case "red" -> RED;
            case "green", "lime" -> GREEN;
            case "blue" -> BLUE;
            case "yellow" -> YELLOW;
            case "cyan", "aqua" -> CYAN;
            case "magenta", "fuchsia" -> MAGENTA;
            default -> throw new IllegalArgumentException("Unknown color");
        };
    }

    /** A plain colour as a pixel of a picture, whose colours are already multiplied by their alpha. */
    static int premultiply(int color) {
        int a = color >>> 24;
        if (a == 255) return color;
        if (a == 0) return 0;
        return a << 24 | part(color >> 16 & 0xFF, a) << 16 | part(color >> 8 & 0xFF, a) << 8 | part(color & 0xFF, a);
    }

    private static int part(int value, int alpha) {
        return (value * alpha + 127) / 255;
    }

    static int unpremultiply(int pixel) {
        int a = pixel >>> 24;
        if (a == 255 || a == 0) return pixel;
        return a << 24 | whole(pixel >> 16 & 0xFF, a) << 16 | whole(pixel >> 8 & 0xFF, a) << 8 | whole(pixel & 0xFF, a);
    }

    private static int whole(int value, int alpha) {
        return Math.min(255, (value * 255 + alpha / 2) / alpha);
    }
}
