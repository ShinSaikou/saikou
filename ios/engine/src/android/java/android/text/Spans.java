package android.text;

import java.lang.reflect.Array;
import java.util.ArrayList;
import java.util.List;

/** The marks on a stretch of text. */
class Spans {
    private record Mark(Object what, int start, int end, int flags) {
    }

    private final List<Mark> marks = new ArrayList<>();

    void copyFrom(CharSequence source) {
        if (!(source instanceof Spanned spanned)) return;
        for (Object what : spanned.getSpans(0, spanned.length(), Object.class)) {
            set(what, spanned.getSpanStart(what), spanned.getSpanEnd(what), spanned.getSpanFlags(what), spanned.length());
        }
    }

    void set(Object what, int start, int end, int flags, int length) {
        if (start < 0 || end < start || end > length) {
            throw new IndexOutOfBoundsException("setSpan (" + start + " ... " + end + ") in a text of " + length);
        }
        remove(what);
        marks.add(new Mark(what, start, end, flags));
    }

    void remove(Object what) {
        marks.removeIf(mark -> mark.what == what);
    }

    private Mark find(Object what) {
        for (Mark mark : marks) if (mark.what == what) return mark;
        return null;
    }

    int start(Object what) {
        Mark mark = find(what);
        return mark == null ? -1 : mark.start;
    }

    int end(Object what) {
        Mark mark = find(what);
        return mark == null ? -1 : mark.end;
    }

    int flags(Object what) {
        Mark mark = find(what);
        return mark == null ? 0 : mark.flags;
    }

    @SuppressWarnings("unchecked")
    <T> T[] in(int start, int end, Class<T> type) {
        List<Object> found = new ArrayList<>();
        for (Mark mark : marks) {
            boolean touches = mark.start == mark.end || start == end
                ? mark.start <= end && mark.end >= start
                : mark.start < end && mark.end > start;
            if (touches && type.isInstance(mark.what)) found.add(mark.what);
        }
        return found.toArray((T[]) Array.newInstance(type, found.size()));
    }

    int next(int start, int limit, Class<?> type) {
        int next = limit;
        for (Mark mark : marks) {
            if (!type.isInstance(mark.what)) continue;
            if (mark.start > start && mark.start < next) next = mark.start;
            if (mark.end > start && mark.end < next) next = mark.end;
        }
        return next;
    }

    /** Moves the marks when {@code removed} characters at {@code at} make way for {@code added}. */
    void shift(int at, int removed, int added) {
        marks.replaceAll(mark -> new Mark(
            mark.what, moved(mark.start, at, removed, added), moved(mark.end, at, removed, added), mark.flags
        ));
    }

    private static int moved(int index, int at, int removed, int added) {
        if (index <= at) return index;
        return index >= at + removed ? index - removed + added : at + added;
    }

    void clear() {
        marks.clear();
    }
}
