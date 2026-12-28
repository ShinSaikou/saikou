package android.text;

public class SpannableString implements Spannable {
    private final String text;
    private final Spans spans = new Spans();

    public SpannableString(CharSequence source) {
        text = source.toString();
        spans.copyFrom(source);
    }

    public static SpannableString valueOf(CharSequence source) {
        return source instanceof SpannableString spannable ? spannable : new SpannableString(source);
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
        return text;
    }
}
