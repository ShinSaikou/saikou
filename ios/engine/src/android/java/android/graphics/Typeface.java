package android.graphics;

import java.io.File;

public class Typeface {
    public static final int NORMAL = 0;
    public static final int BOLD = 1;
    public static final int ITALIC = 2;
    public static final int BOLD_ITALIC = 3;

    public static final Typeface DEFAULT = new Typeface(null, null, NORMAL);
    public static final Typeface DEFAULT_BOLD = new Typeface(null, null, BOLD);
    public static final Typeface SANS_SERIF = new Typeface(null, "sans-serif", NORMAL);
    public static final Typeface SERIF = new Typeface(null, "serif", NORMAL);
    public static final Typeface MONOSPACE = new Typeface(null, "monospace", NORMAL);

    final String file;
    final String family;
    private final int style;

    private Typeface(String file, String family, int style) {
        this.file = file;
        this.family = family;
        this.style = style;
    }

    public static Typeface create(Typeface family, int style) {
        Typeface base = family == null ? DEFAULT : family;
        return new Typeface(base.file, base.family, style);
    }

    public static Typeface create(String familyName, int style) {
        return new Typeface(null, familyName, style);
    }

    public static Typeface defaultFromStyle(int style) {
        return new Typeface(null, null, style);
    }

    public static Typeface createFromFile(File file) {
        return createFromFile(file.getAbsolutePath());
    }

    public static Typeface createFromFile(String path) {
        if (!new File(path).isFile()) throw new RuntimeException("Font asset not found " + path);
        return new Typeface(path, null, NORMAL);
    }

    public int getStyle() {
        return style;
    }

    public final boolean isBold() {
        return (style & BOLD) != 0;
    }

    public final boolean isItalic() {
        return (style & ITALIC) != 0;
    }
}
