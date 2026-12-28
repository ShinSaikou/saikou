package android.content.res;

import android.os.LocaleList;
import java.util.Locale;

public final class Configuration {
    public static final int ORIENTATION_PORTRAIT = 1;
    public static final int ORIENTATION_LANDSCAPE = 2;
    public static final int UI_MODE_NIGHT_MASK = 0x30;
    public static final int UI_MODE_NIGHT_NO = 0x10;
    public static final int UI_MODE_NIGHT_YES = 0x20;

    public int orientation = ORIENTATION_PORTRAIT;
    public int uiMode = 1 | UI_MODE_NIGHT_NO;
    public int screenWidthDp = 411;
    public int screenHeightDp = 914;
    public int densityDpi = 420;
    public float fontScale = 1f;
    public Locale locale = Locale.getDefault();

    public Configuration() {
    }

    public LocaleList getLocales() {
        return new LocaleList(locale);
    }

    public boolean isNightModeActive() {
        return (uiMode & UI_MODE_NIGHT_MASK) == UI_MODE_NIGHT_YES;
    }
}
