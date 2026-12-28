package android.widget;

import android.content.Context;
import android.text.Editable;
import android.text.SpannableStringBuilder;

public class EditText extends TextView {
    public EditText(Context context) {
        super(context);
    }

    @Override
    public Editable getText() {
        return text instanceof Editable editable ? editable : new SpannableStringBuilder(text);
    }

    public void setSelection(int index) {
    }

    public void setSelection(int start, int stop) {
    }

    public void selectAll() {
    }
}
