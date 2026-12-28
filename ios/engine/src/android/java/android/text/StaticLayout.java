package android.text;

import android.graphics.Paint;
import java.text.BreakIterator;

/** Breaks text into lines that fit a width, as many words to a line as go. */
public class StaticLayout extends Layout {
    public StaticLayout(
        CharSequence source, TextPaint paint, int width, Alignment align,
        float spacingmult, float spacingadd, boolean includepad
    ) {
        super(source, paint, width, align);
        breakLines(spacingmult, spacingadd, includepad, Integer.MAX_VALUE);
    }

    private StaticLayout(Builder b) {
        super(b.text, b.paint, b.width, b.alignment);
        breakLines(b.spacingMult, b.spacingAdd, b.includePad, b.maxLines);
    }

    private void breakLines(float mult, float add, boolean pad, int maxLines) {
        String all = text.toString();
        float[] advances = new float[all.length()];
        for (Run run : runs(0, all.length(), true)) {
            float[] widths = new float[run.end() - run.start()];
            run.paint().getTextWidths(all.substring(run.start(), run.end()), widths);
            System.arraycopy(widths, 0, advances, run.start(), widths.length);
        }
        Paint.FontMetrics metrics = paint.getFontMetrics();
        BreakIterator breaks = BreakIterator.getLineInstance();
        breaks.setText(all);
        float y = 0;
        int start = 0;
        while (start <= all.length() && lines.size() < maxLines) {
            int newline = all.indexOf('\n', start);
            int paragraph = newline < 0 ? all.length() : newline;
            if (start == all.length() && newline < 0 && !lines.isEmpty() && !all.endsWith("\n")) break;
            int end = lineEnd(all, advances, breaks, start, paragraph);
            float above = -(pad && lines.isEmpty() ? metrics.top : metrics.ascent);
            boolean last = end == paragraph && newline < 0;
            float below = pad && last ? metrics.bottom : metrics.descent;
            float height = above + below;
            if (!last) height = height * mult + add;
            lines.add(new Line(start, end, width(all, advances, start, end), y, y + above, y + height));
            y += height;
            start = end == paragraph ? paragraph + 1 : end;
            if (last) break;
        }
    }

    /** The end of the line that begins at {@code start}: the last break that fits, or a cut inside a long word. */
    private int lineEnd(String all, float[] advances, BreakIterator breaks, int start, int paragraph) {
        float used = 0;
        int fits = start;
        while (fits < paragraph) {
            used += advances[fits];
            if (used > width && !Character.isWhitespace(all.charAt(fits))) break;
            fits++;
        }
        if (fits >= paragraph) return paragraph;
        int at = breaks.isBoundary(fits) ? fits : breaks.preceding(fits);
        if (at > start) return at;
        int cut = Math.max(fits, start + 1);
        return cut < paragraph && Character.isLowSurrogate(all.charAt(cut)) ? cut + 1 : cut;
    }

    private static float width(String all, float[] advances, int start, int end) {
        int last = end;
        while (last > start && Character.isWhitespace(all.charAt(last - 1))) last--;
        float width = 0;
        for (int i = start; i < last; i++) width += advances[i];
        return width;
    }

    public static final class Builder {
        private final CharSequence text;
        private final TextPaint paint;
        private final int width;
        private Alignment alignment = Alignment.ALIGN_NORMAL;
        private float spacingMult = 1;
        private float spacingAdd;
        private boolean includePad = true;
        private int maxLines = Integer.MAX_VALUE;

        private Builder(CharSequence text, TextPaint paint, int width) {
            this.text = text;
            this.paint = paint;
            this.width = width;
        }

        public static Builder obtain(CharSequence source, int start, int end, TextPaint paint, int width) {
            boolean whole = start == 0 && end == source.length();
            return new Builder(whole ? source : source.subSequence(start, end), paint, width);
        }

        public Builder setAlignment(Alignment alignment) {
            this.alignment = alignment;
            return this;
        }

        public Builder setLineSpacing(float spacingAdd, float spacingMult) {
            this.spacingAdd = spacingAdd;
            this.spacingMult = spacingMult;
            return this;
        }

        public Builder setIncludePad(boolean includePad) {
            this.includePad = includePad;
            return this;
        }

        public Builder setMaxLines(int maxLines) {
            this.maxLines = maxLines;
            return this;
        }

        public Builder setBreakStrategy(int breakStrategy) {
            return this;
        }

        public Builder setHyphenationFrequency(int hyphenationFrequency) {
            return this;
        }

        public Builder setJustificationMode(int justificationMode) {
            return this;
        }

        public StaticLayout build() {
            return new StaticLayout(this);
        }
    }
}
