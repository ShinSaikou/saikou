package android.text;

public class SpannableStringBuilder implements Editable {
    private final StringBuilder text;
    private final Spans spans = new Spans();

    public SpannableStringBuilder() {
        this("");
    }

    public SpannableStringBuilder(CharSequence text) {
        this.text = new StringBuilder(text);
        spans.copyFrom(text);
    }

    @Override
    public SpannableStringBuilder replace(int st, int en, CharSequence text) {
        this.text.replace(st, en, text.toString());
        spans.shift(st, en - st, text.length());
        return this;
    }

    @Override
    public SpannableStringBuilder insert(int where, CharSequence text) {
        return replace(where, where, text);
    }

    @Override
    public SpannableStringBuilder delete(int st, int en) {
        return replace(st, en, "");
    }

    @Override
    public SpannableStringBuilder append(CharSequence text) {
        return replace(length(), length(), text);
    }

    @Override
    public SpannableStringBuilder append(CharSequence text, int start, int end) {
        return append(text.subSequence(start, end));
    }

    @Override
    public SpannableStringBuilder append(char text) {
        return append(String.valueOf(text));
    }

    public SpannableStringBuilder append(CharSequence text, Object what, int flags) {
        int start = length();
        append(text);
        setSpan(what, start, length(), flags);
        return this;
    }

    @Override
    public void clear() {
        text.setLength(0);
        spans.clear();
    }

    @Override
    public void setSpan(Object what, int start, int end, int flags) {
        spans.set(what, start, end, flags, text.length());
    }

    @Override
    public void removeSpan(Object what) {
        spans.remove(what);
    }

    @Override
    public <T> T[] getSpans(int start, int end, Class<T> type) {
        return spans.in(start, end, type);
    }

    @Override
    public int getSpanStart(Object tag) {
        return spans.start(tag);
    }

    @Override
    public int getSpanEnd(Object tag) {
        return spans.end(tag);
    }

    @Override
    public int getSpanFlags(Object tag) {
        return spans.flags(tag);
    }

    @Override
    public int nextSpanTransition(int start, int limit, Class type) {
        return spans.next(start, limit, type);
    }

    @Override
    public int length() {
        return text.length();
    }

    @Override
    public char charAt(int index) {
        return text.charAt(index);
    }

    @Override
    public CharSequence subSequence(int start, int end) {
        return text.substring(start, end);
    }

    @Override
    public String toString() {
        return text.toString();
    }
}
