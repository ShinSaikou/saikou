package android.widget;

import android.content.Context;
import android.graphics.Typeface;
import android.text.SpannableStringBuilder;
import android.text.TextWatcher;
import android.text.method.MovementMethod;
import android.text.method.TransformationMethod;
import android.view.View;
import java.util.ArrayList;
import java.util.List;

public class TextView extends View {
    private final List<TextWatcher> watchers = new ArrayList<>();
    private CharSequence hint;
    private CharSequence error;
    private int inputType;
    CharSequence text = "";

    public TextView(Context context) {
        super(context);
    }

    public CharSequence getText() {
        return text;
    }

    public final void setText(CharSequence text) {
        CharSequence before = this.text;
        CharSequence after = text == null ? "" : text;
        for (TextWatcher w : List.copyOf(watchers)) w.beforeTextChanged(before, 0, before.length(), after.length());
        this.text = after;
        for (TextWatcher w : List.copyOf(watchers)) w.onTextChanged(after, 0, before.length(), after.length());
        for (TextWatcher w : List.copyOf(watchers)) w.afterTextChanged(new SpannableStringBuilder(after));
    }

    public void addTextChangedListener(TextWatcher watcher) {
        watchers.add(watcher);
    }

    public void removeTextChangedListener(TextWatcher watcher) {
        watchers.remove(watcher);
    }

    public final void setHint(CharSequence hint) {
        this.hint = hint;
    }

    public CharSequence getHint() {
        return hint;
    }

    public void setError(CharSequence error) {
        this.error = error;
    }

    public CharSequence getError() {
        return error;
    }

    public void setInputType(int type) {
        inputType = type;
    }

    public int getInputType() {
        return inputType;
    }

    public int length() {
        return text.length();
    }

    public void setTextColor(int color) {
    }

    public final int getCurrentTextColor() {
        return 0xFF000000;
    }

    public void setTextSize(float size) {
    }

    public void setTypeface(Typeface tf) {
    }

    public void setGravity(int gravity) {
    }

    public void setSingleLine(boolean singleLine) {
    }

    public void setHorizontallyScrolling(boolean whether) {
    }

    public final void setTransformationMethod(TransformationMethod method) {
    }

    public final void setMovementMethod(MovementMethod movement) {
    }

    public int getSelectionStart() {
        return 0;
    }

    public int getSelectionEnd() {
        return 0;
    }
}
