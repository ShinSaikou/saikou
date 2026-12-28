package androidx.preference;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.ArrayList;
import java.util.List;

public abstract class PreferenceGroup extends Preference {
    private final List<Preference> preferences = new ArrayList<>();

    public PreferenceGroup(Context context) {
        super(context);
    }

    public boolean addPreference(Preference preference) {
        if (preferences.contains(preference)) return true;
        if (preference.hasKey() && findPreference(preference.getKey()) != null) {
            android.util.Log.e("PreferenceGroup", "Found duplicated key: \"" + preference.getKey() + "\"");
        }
        preferences.add(preference);
        if (getSharedPreferences() != null) preference.attach(getSharedPreferences());
        return true;
    }

    public boolean removePreference(Preference preference) {
        return preferences.remove(preference);
    }

    public void removeAll() {
        preferences.clear();
    }

    public int getPreferenceCount() {
        return preferences.size();
    }

    public Preference getPreference(int index) {
        return preferences.get(index);
    }

    @SuppressWarnings("unchecked")
    public <T extends Preference> T findPreference(CharSequence key) {
        for (Preference preference : preferences) {
            if (key.toString().equals(preference.getKey())) return (T) preference;
            if (preference instanceof PreferenceGroup group) {
                T inside = group.findPreference(key);
                if (inside != null) return inside;
            }
        }
        return null;
    }

    @Override
    void attach(SharedPreferences store) {
        super.attach(store);
        for (Preference preference : preferences) preference.attach(store);
    }
}
