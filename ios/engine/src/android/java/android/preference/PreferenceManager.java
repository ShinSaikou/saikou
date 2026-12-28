package android.preference;

import android.content.Context;
import android.content.SharedPreferences;

/** The old home of {@link androidx.preference.PreferenceManager}. Both read the same settings. */
public class PreferenceManager {
    private PreferenceManager() {
    }

    public static SharedPreferences getDefaultSharedPreferences(Context context) {
        return androidx.preference.PreferenceManager.getDefaultSharedPreferences(context);
    }
}
