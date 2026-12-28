package androidx.preference;

import android.content.Context;

public class ListPreference extends DialogPreference {
    private CharSequence[] entries;
    private CharSequence[] entryValues;
    private String value;
    private String format;

    public ListPreference(Context context) {
        super(context);
    }

    public CharSequence[] getEntries() {
        return entries;
    }

    public void setEntries(CharSequence[] entries) {
        this.entries = entries;
    }

    public CharSequence[] getEntryValues() {
        return entryValues;
    }

    public void setEntryValues(CharSequence[] entryValues) {
        this.entryValues = entryValues;
    }

    public String getValue() {
        return value;
    }

    public void setValue(String value) {
        this.value = value;
        persistString(value);
    }

    public void setValueIndex(int index) {
        if (entryValues != null) setValue(entryValues[index].toString());
    }

    public int findIndexOfValue(String value) {
        if (value != null && entryValues != null) {
            for (int i = entryValues.length - 1; i >= 0; i--) if (value.contentEquals(entryValues[i])) return i;
        }
        return -1;
    }

    public CharSequence getEntry() {
        int index = findIndexOfValue(value);
        return index >= 0 && entries != null && index < entries.length ? entries[index] : null;
    }

    @Override
    public void setSummary(CharSequence summary) {
        super.setSummary(summary);
        format = summary == null ? null : summary.toString();
    }

    /** `%s` in a list's summary stands for the chosen entry. */
    @Override
    public CharSequence getSummary() {
        if (getSummaryProvider() != null || format == null) return super.getSummary();
        CharSequence entry = getEntry();
        try {
            return String.format(format, entry == null ? "" : entry);
        } catch (java.util.IllegalFormatException e) {
            return format;
        }
    }

    @Override
    protected void onSetInitialValue(Object defaultValue) {
        value = getPersistedString((String) defaultValue);
    }
}
