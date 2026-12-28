package android.text;

import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.text.style.CharacterStyle;
import android.text.style.MetricAffectingSpan;
import java.util.ArrayList;
import java.util.List;

/** Text laid out in lines. */
public abstract class Layout {
    public enum Alignment { ALIGN_NORMAL, ALIGN_OPPOSITE, ALIGN_CENTER, ALIGN_LEFT, ALIGN_RIGHT }

    public static final int BREAK_STRATEGY_SIMPLE = 0;
    public static final int BREAK_STRATEGY_HIGH_QUALITY = 1;
    public static final int BREAK_STRATEGY_BALANCED = 2;
    public static final int HYPHENATION_FREQUENCY_NONE = 0;
    public static final int HYPHENATION_FREQUENCY_NORMAL = 1;
    public static final int HYPHENATION_FREQUENCY_FULL = 2;

    /** A line: its characters, its width without the spaces at its end, and where it sits. */
    record Line(int start, int end, float width, float top, float baseline, float bottom) {
    }

    /** A stretch of text that is drawn in one style. */
    record Run(int start, int end, TextPaint paint) {
    }

    final CharSequence text;
    final TextPaint paint;
    final int width;
    final Alignment alignment;
    final List<Line> lines = new ArrayList<>();

    Layout(CharSequence text, TextPaint paint, int width, Alignment alignment) {
        this.text = text;
        this.paint = paint;
        this.width = width;
        this.alignment = alignment;
    }

    /** {@code measured}: only the styles that change how much room the text takes. */
    final List<Run> runs(int start, int end, boolean measured) {
        if (!(text instanceof Spanned spanned)) return start < end ? List.of(new Run(start, end, paint)) : List.of();
        List<Run> runs = new ArrayList<>();
        for (int from = start; from < end; ) {
            int to = spanned.nextSpanTransition(from, end, CharacterStyle.class);
            TextPaint styled = paint;
            for (CharacterStyle span : spanned.getSpans(from, to, CharacterStyle.class)) {
                if (styled == paint) {
                    styled = new TextPaint();
                    styled.set(paint);
                }
                if (!measured) span.updateDrawState(styled);
                else if (span instanceof MetricAffectingSpan sized) sized.updateMeasureState(styled);
            }
            runs.add(new Run(from, to, styled));
            from = to;
        }
        return runs;
    }

    public void draw(Canvas c) {
        for (Line line : lines) {
            float x = switch (alignment) {
                case ALIGN_NORMAL, ALIGN_LEFT -> 0;
                case ALIGN_CENTER -> (width - line.width) / 2;
                case ALIGN_OPPOSITE, ALIGN_RIGHT -> width - line.width;
            };
            for (Run run : runs(line.start, line.end, false)) {
                String words = text.subSequence(run.start, run.end).toString();
                float wide = run.paint.measureText(words);
                if (run.paint.bgColor >>> 24 != 0) {
                    Paint back = new Paint();
                    back.setColor(run.paint.bgColor);
                    c.drawRect(x, line.top, x + wide, line.bottom, back);
                }
                Paint start = new Paint(run.paint);
                start.setTextAlign(Paint.Align.LEFT);
                c.drawText(words, x, line.baseline, start);
                x += wide;
            }
        }
    }

    public final CharSequence getText() {
        return text;
    }

    public final TextPaint getPaint() {
        return paint;
    }

    public final int getWidth() {
        return width;
    }

    public final Alignment getAlignment() {
        return alignment;
    }

    public int getLineCount() {
        return lines.size();
    }

    public int getHeight() {
        return lines.isEmpty() ? 0 : Math.round(lines.get(lines.size() - 1).bottom);
    }

    public int getLineStart(int line) {
        return lines.get(line).start;
    }

    public final int getLineEnd(int line) {
        return lines.get(line).end;
    }

    public int getLineTop(int line) {
        return line == lines.size() ? getHeight() : Math.round(lines.get(line).top);
    }

    public final int getLineBottom(int line) {
        return Math.round(lines.get(line).bottom);
    }

    public final int getLineBaseline(int line) {
        return Math.round(lines.get(line).baseline);
    }

    public float getLineWidth(int line) {
        return lines.get(line).width;
    }

    public float getLineMax(int line) {
        return lines.get(line).width;
    }

    public static float getDesiredWidth(CharSequence source, TextPaint paint) {
        float widest = 0;
        for (String line : source.toString().split("\n")) widest = Math.max(widest, paint.measureText(line));
        return widest;
    }
}
