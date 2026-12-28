package androidx.preference;

import android.content.Context;
import android.widget.EditText;

public class EditTextPreference extends DialogPreference {
    private String text;
    private OnBindEditTextListener onBind;

    public interface OnBindEditTextListener {
        void onBindEditText(EditText editText);
    }

    public EditTextPreference(Context context) {
        super(context);
    }

    public String getText() {
        return text;
    }

    public void setText(String text) {
        this.text = text;
        persistString(text);
    }

    public void setOnBindEditTextListener(OnBindEditTextListener onBindEditTextListener) {
        onBind = onBindEditTextListener;
    }

    /** Package private on Android; the settings screen asks for it to try a text before saving it. */
    public OnBindEditTextListener getOnBindEditTextListener() {
        return onBind;
    }

    @Override
    protected void onSetInitialValue(Object defaultValue) {
        text = getPersistedString((String) defaultValue);
    }
}
