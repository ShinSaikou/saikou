package android.content.res;

import android.util.DisplayMetrics;

/** The screen's measures. There are no app resources for an extension to read. */
public class Resources {
    private static final Resources SYSTEM = new Resources(new AssetManager(Resources.class.getClassLoader()));

    private final AssetManager assets;
    private final DisplayMetrics metrics = new DisplayMetrics();
    private final Configuration configuration = new Configuration();

    public Resources(AssetManager assets) {
        this.assets = assets;
    }

    public static Resources getSystem() {
        return SYSTEM;
    }

    public DisplayMetrics getDisplayMetrics() {
        return metrics;
    }

    public Configuration getConfiguration() {
        return configuration;
    }

    public AssetManager getAssets() {
        return assets;
    }

    public CharSequence getText(int id) {
        return getString(id);
    }

    public String getString(int id) {
        throw new NotFoundException("String resource ID #0x" + Integer.toHexString(id));
    }

    public String getString(int id, Object... formatArgs) {
        return String.format(getString(id), formatArgs);
    }

    public int getIdentifier(String name, String defType, String defPackage) {
        return 0;
    }

    public static class NotFoundException extends RuntimeException {
        public NotFoundException(String name) {
            super(name);
        }
    }
}
