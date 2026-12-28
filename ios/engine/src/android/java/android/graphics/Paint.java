package android.graphics;

import com.shinsaikou.engine.Platform;

public class Paint {
    public static final int ANTI_ALIAS_FLAG = 1;
    public static final int FILTER_BITMAP_FLAG = 2;
    public static final int DITHER_FLAG = 4;
    public static final int FAKE_BOLD_TEXT_FLAG = 32;
    public static final int LINEAR_TEXT_FLAG = 64;
    public static final int SUBPIXEL_TEXT_FLAG = 128;

    public enum Style { FILL, STROKE, FILL_AND_STROKE }

    public enum Cap { BUTT, ROUND, SQUARE }

    public enum Join { MITER, ROUND, BEVEL }

    public enum Align { LEFT, CENTER, RIGHT }

    public static class FontMetrics {
        public float top;
        public float ascent;
        public float descent;
        public float bottom;
        public float leading;
    }

    public static class FontMetricsInt {
        public int top;
        public int ascent;
        public int descent;
        public int bottom;
        public int leading;
    }

    private int flags;
    private int color = Color.BLACK;
    private Style style = Style.FILL;
    private Cap cap = Cap.BUTT;
    private Join join = Join.MITER;
    private Align align = Align.LEFT;
    private float strokeWidth;
    private float strokeMiter = 4;
    private float textSize = 12;
    private float textScaleX = 1;
    private float letterSpacing;
    private Typeface typeface;
    private ColorFilter colorFilter;

    public Paint() {
        this(0);
    }

    public Paint(int flags) {
        this.flags = flags;
    }

    public Paint(Paint paint) {
        set(paint);
    }

    public void set(Paint src) {
        flags = src.flags;
        color = src.color;
        style = src.style;
        cap = src.cap;
        join = src.join;
        align = src.align;
        strokeWidth = src.strokeWidth;
        strokeMiter = src.strokeMiter;
        textSize = src.textSize;
        textScaleX = src.textScaleX;
        letterSpacing = src.letterSpacing;
        typeface = src.typeface;
        colorFilter = src.colorFilter;
    }

    public void reset() {
        set(new Paint());
    }

    public int getFlags() {
        return flags;
    }

    public void setFlags(int flags) {
        this.flags = flags;
    }

    private void flag(int flag, boolean on) {
        flags = on ? flags | flag : flags & ~flag;
    }

    public final boolean isAntiAlias() {
        return (flags & ANTI_ALIAS_FLAG) != 0;
    }

    public void setAntiAlias(boolean aa) {
        flag(ANTI_ALIAS_FLAG, aa);
    }

    public final boolean isFilterBitmap() {
        return (flags & FILTER_BITMAP_FLAG) != 0;
    }

    public void setFilterBitmap(boolean filter) {
        flag(FILTER_BITMAP_FLAG, filter);
    }

    public void setDither(boolean dither) {
        flag(DITHER_FLAG, dither);
    }

    public void setFakeBoldText(boolean fakeBoldText) {
        flag(FAKE_BOLD_TEXT_FLAG, fakeBoldText);
    }

    public void setSubpixelText(boolean subpixelText) {
        flag(SUBPIXEL_TEXT_FLAG, subpixelText);
    }

    public int getColor() {
        return color;
    }

    public void setColor(int color) {
        this.color = color;
    }

    public int getAlpha() {
        return color >>> 24;
    }

    public void setAlpha(int a) {
        color = color & 0xFFFFFF | a << 24;
    }

    public void setARGB(int a, int r, int g, int b) {
        color = Color.argb(a, r, g, b);
    }

    public Style getStyle() {
        return style;
    }

    public void setStyle(Style style) {
        this.style = style;
    }

    public Cap getStrokeCap() {
        return cap;
    }

    public void setStrokeCap(Cap cap) {
        this.cap = cap;
    }

    public Join getStrokeJoin() {
        return join;
    }

    public void setStrokeJoin(Join join) {
        this.join = join;
    }

    public float getStrokeMiter() {
        return strokeMiter;
    }

    public void setStrokeMiter(float miter) {
        strokeMiter = miter;
    }

    public float getStrokeWidth() {
        return strokeWidth;
    }

    public void setStrokeWidth(float width) {
        strokeWidth = width;
    }

    public ColorFilter getColorFilter() {
        return colorFilter;
    }

    public ColorFilter setColorFilter(ColorFilter filter) {
        colorFilter = filter;
        return filter;
    }

    public Align getTextAlign() {
        return align;
    }

    public void setTextAlign(Align align) {
        this.align = align;
    }

    public float getTextSize() {
        return textSize;
    }

    public void setTextSize(float textSize) {
        if (textSize >= 0) this.textSize = textSize;
    }

    public float getTextScaleX() {
        return textScaleX;
    }

    public void setTextScaleX(float scaleX) {
        textScaleX = scaleX;
    }

    public float getLetterSpacing() {
        return letterSpacing;
    }

    public void setLetterSpacing(float letterSpacing) {
        this.letterSpacing = letterSpacing;
    }

    public Typeface getTypeface() {
        return typeface;
    }

    public Typeface setTypeface(Typeface typeface) {
        this.typeface = typeface;
        return typeface;
    }

    Platform.Font font() {
        Typeface face = typeface == null ? Typeface.DEFAULT : typeface;
        boolean bold = face.isBold() || (flags & FAKE_BOLD_TEXT_FLAG) != 0;
        return new Platform.Font(face.file, face.family, bold, face.isItalic(), textSize, letterSpacing * textSize, textScaleX);
    }

    Platform.Pen pen() {
        return new Platform.Pen(color, style.ordinal(), strokeWidth, cap.ordinal(), join.ordinal(), strokeMiter, isAntiAlias());
    }

    public float measureText(String text) {
        float width = 0;
        for (float advance : Platform.graphics.advances(text, font())) width += advance;
        return width;
    }

    public float measureText(String text, int start, int end) {
        return measureText(text.substring(start, end));
    }

    public float measureText(CharSequence text, int start, int end) {
        return measureText(text.subSequence(start, end).toString());
    }

    public int getTextWidths(String text, float[] widths) {
        float[] advances = Platform.graphics.advances(text, font());
        System.arraycopy(advances, 0, widths, 0, advances.length);
        return advances.length;
    }

    /** The box a line of text takes, from the font's measures instead of each letter's outline. */
    public void getTextBounds(String text, int start, int end, Rect bounds) {
        float[] metrics = Platform.graphics.metrics(font());
        bounds.set(0, -Math.round(metrics[0]), Math.round(measureText(text, start, end)), Math.round(metrics[1]));
    }

    public boolean hasGlyph(String string) {
        return Platform.graphics.hasGlyph(string, font());
    }

    public float ascent() {
        return -Platform.graphics.metrics(font())[0];
    }

    public float descent() {
        return Platform.graphics.metrics(font())[1];
    }

    public FontMetrics getFontMetrics() {
        FontMetrics metrics = new FontMetrics();
        getFontMetrics(metrics);
        return metrics;
    }

    public float getFontMetrics(FontMetrics metrics) {
        float[] values = Platform.graphics.metrics(font());
        metrics.ascent = -values[0];
        metrics.descent = values[1];
        metrics.leading = values[2];
        // The room above the tallest and below the lowest letter, which fonts here don't tell apart.
        metrics.top = metrics.ascent - values[0] * 0.12f;
        metrics.bottom = metrics.descent + values[1] * 0.12f;
        return values[0] + values[1] + values[2];
    }

    public FontMetricsInt getFontMetricsInt() {
        FontMetrics exact = getFontMetrics();
        FontMetricsInt metrics = new FontMetricsInt();
        metrics.top = (int) Math.floor(exact.top);
        metrics.ascent = Math.round(exact.ascent);
        metrics.descent = Math.round(exact.descent);
        metrics.bottom = (int) Math.ceil(exact.bottom);
        metrics.leading = Math.round(exact.leading);
        return metrics;
    }

    public float getFontSpacing() {
        return getFontMetrics(new FontMetrics());
    }
}
