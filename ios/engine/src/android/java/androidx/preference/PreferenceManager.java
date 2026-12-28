package androidx.preference;

import android.content.Context;
import android.content.SharedPreferences;

public class PreferenceManager {
    private final Context context;
    private String name;

    public PreferenceManager(Context context) {
        this.context = context;
        name = getDefaultSharedPreferencesName(context);
    }

    private static String getDefaultSharedPreferencesName(Context context) {
        return context.getPackageName() + "_preferences";
    }

    public static SharedPreferences getDefaultSharedPreferences(Context context) {
        return context.getSharedPreferences(getDefaultSharedPreferencesName(context), Context.MODE_PRIVATE);
    }

    public void setSharedPreferencesName(String sharedPreferencesName) {
        name = sharedPreferencesName;
    }

    public SharedPreferences getSharedPreferences() {
        return context.getSharedPreferences(name, Context.MODE_PRIVATE);
    }

    public PreferenceScreen createPreferenceScreen(Context context) {
        PreferenceScreen screen = new PreferenceScreen(context);
        screen.attach(getSharedPreferences());
        return screen;
    }
}
