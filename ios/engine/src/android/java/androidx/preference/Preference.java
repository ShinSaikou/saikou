package androidx.preference;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.Set;

/**
 * One row of a source's settings. It holds what the app needs to draw the row, and reads and writes
 * its value once it is on a screen, as Android's does.
 */
public class Preference implements Comparable<Preference> {
    private final Context context;
    private String key;
    private CharSequence title;
    private CharSequence summary;
    private Object defaultValue;
    private int order = Integer.MAX_VALUE;
    private boolean enabled = true;
    private boolean visible = true;
    private boolean persistent = true;
    private SharedPreferences store;
    private OnPreferenceChangeListener onChange;
    private OnPreferenceClickListener onClick;
    private SummaryProvider<Preference> summaryProvider;

    public interface OnPreferenceChangeListener {
        boolean onPreferenceChange(Preference preference, Object newValue);
    }

    public interface OnPreferenceClickListener {
        boolean onPreferenceClick(Preference preference);
    }

    public interface SummaryProvider<T extends Preference> {
        CharSequence provideSummary(T preference);
    }

    public Preference(Context context) {
        this.context = context;
    }

    public Context getContext() {
        return context;
    }

    public String getKey() {
        return key;
    }

    public void setKey(String key) {
        this.key = key;
    }

    public boolean hasKey() {
        return key != null && !key.isEmpty();
    }

    public CharSequence getTitle() {
        return title;
    }

    public void setTitle(CharSequence title) {
        this.title = title;
    }

    public CharSequence getSummary() {
        return summaryProvider != null ? summaryProvider.provideSummary(this) : summary;
    }

    public void setSummary(CharSequence summary) {
        if (summaryProvider != null) throw new IllegalStateException("Preference already has a SummaryProvider set.");
        this.summary = summary;
    }

    @SuppressWarnings("unchecked")
    public final void setSummaryProvider(SummaryProvider<? extends Preference> summaryProvider) {
        this.summaryProvider = (SummaryProvider<Preference>) summaryProvider;
    }

    public final SummaryProvider<? extends Preference> getSummaryProvider() {
        return summaryProvider;
    }

    /** Not in Android's public API: what the app shows when nothing is stored. */
    public Object getDefaultValue() {
        return defaultValue;
    }

    public void setDefaultValue(Object defaultValue) {
        this.defaultValue = defaultValue;
    }

    public boolean isEnabled() {
        return enabled;
    }

    public void setEnabled(boolean enabled) {
        this.enabled = enabled;
    }

    public final boolean isVisible() {
        return visible;
    }

    public final void setVisible(boolean visible) {
        this.visible = visible;
    }

    public boolean isPersistent() {
        return persistent;
    }

    public void setPersistent(boolean persistent) {
        this.persistent = persistent;
    }

    public int getOrder() {
        return order;
    }

    public void setOrder(int order) {
        this.order = order;
    }

    public void setIconSpaceReserved(boolean iconSpaceReserved) {
    }

    public void setSingleLineTitle(boolean singleLineTitle) {
    }

    public void setSelectable(boolean selectable) {
    }

    public void setDependency(String dependencyKey) {
    }

    public OnPreferenceChangeListener getOnPreferenceChangeListener() {
        return onChange;
    }

    public void setOnPreferenceChangeListener(OnPreferenceChangeListener listener) {
        onChange = listener;
    }

    public OnPreferenceClickListener getOnPreferenceClickListener() {
        return onClick;
    }

    public void setOnPreferenceClickListener(OnPreferenceClickListener listener) {
        onClick = listener;
    }

    public boolean callChangeListener(Object newValue) {
        return onChange == null || onChange.onPreferenceChange(this, newValue);
    }

    public SharedPreferences getSharedPreferences() {
        return store;
    }

    protected boolean shouldPersist() {
        return store != null && persistent && hasKey();
    }

    /** Called when the row joins a screen: takes the stored value, or else the default. */
    void attach(SharedPreferences store) {
        this.store = store;
        if (shouldPersist() && store.contains(key)) onSetInitialValue(null);
        else if (defaultValue != null) onSetInitialValue(defaultValue);
    }

    protected void onSetInitialValue(Object defaultValue) {
    }

    protected String getPersistedString(String defaultReturnValue) {
        return shouldPersist() ? store.getString(key, defaultReturnValue) : defaultReturnValue;
    }

    protected boolean persistString(String value) {
        if (shouldPersist()) store.edit().putString(key, value).apply();
        return shouldPersist();
    }

    public Set<String> getPersistedStringSet(Set<String> defaultReturnValue) {
        return shouldPersist() ? store.getStringSet(key, defaultReturnValue) : defaultReturnValue;
    }

    public boolean persistStringSet(Set<String> values) {
        if (shouldPersist()) store.edit().putStringSet(key, values).apply();
        return shouldPersist();
    }

    protected boolean getPersistedBoolean(boolean defaultReturnValue) {
        return shouldPersist() ? store.getBoolean(key, defaultReturnValue) : defaultReturnValue;
    }

    protected boolean persistBoolean(boolean value) {
        if (shouldPersist()) store.edit().putBoolean(key, value).apply();
        return shouldPersist();
    }

    protected int getPersistedInt(int defaultReturnValue) {
        return shouldPersist() ? store.getInt(key, defaultReturnValue) : defaultReturnValue;
    }

    protected boolean persistInt(int value) {
        if (shouldPersist()) store.edit().putInt(key, value).apply();
        return shouldPersist();
    }

    protected void notifyChanged() {
    }

    @Override
    public int compareTo(Preference other) {
        return Integer.compare(order, other.order);
    }
}
