package android.content;

import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.res.AssetManager;
import android.content.res.Resources;
import android.os.Looper;
import java.io.File;
import java.util.concurrent.Executor;

public abstract class Context {
    public static final int MODE_PRIVATE = 0;
    public static final int MODE_APPEND = 0x8000;
    public static final int MODE_MULTI_PROCESS = 4;
    public static final String ACTIVITY_SERVICE = "activity";
    public static final String CLIPBOARD_SERVICE = "clipboard";
    public static final String CONNECTIVITY_SERVICE = "connectivity";
    public static final String DISPLAY_SERVICE = "display";
    public static final String WINDOW_SERVICE = "window";

    public abstract Context getApplicationContext();

    public abstract PackageManager getPackageManager();

    public abstract String getPackageName();

    public abstract ApplicationInfo getApplicationInfo();

    public abstract Resources getResources();

    public abstract AssetManager getAssets();

    public abstract ClassLoader getClassLoader();

    public abstract SharedPreferences getSharedPreferences(String name, int mode);

    public abstract boolean deleteSharedPreferences(String name);

    public abstract File getDataDir();

    public abstract File getFilesDir();

    public abstract File getCacheDir();

    /** The service, or null: an extension gets none of the system's but what a test of memory needs. */
    public abstract Object getSystemService(String name);

    public abstract String getSystemServiceName(Class<?> serviceClass);

    public abstract void startActivity(Intent intent);

    public File getNoBackupFilesDir() {
        return folder(new File(getDataDir(), "no_backup"));
    }

    public File getCodeCacheDir() {
        return folder(new File(getCacheDir(), "code_cache"));
    }

    public File getExternalCacheDir() {
        return folder(new File(getCacheDir(), "external"));
    }

    public File getExternalFilesDir(String type) {
        File external = new File(getFilesDir(), "external");
        return folder(type == null ? external : new File(external, type));
    }

    public File getDir(String name, int mode) {
        return folder(new File(getDataDir(), "app_" + name));
    }

    public File getFileStreamPath(String name) {
        return new File(getFilesDir(), name);
    }

    public File getDatabasePath(String name) {
        return new File(folder(new File(getDataDir(), "databases")), name);
    }

    private static File folder(File folder) {
        folder.mkdirs();
        return folder;
    }

    @SuppressWarnings("unchecked")
    public final <T> T getSystemService(Class<T> serviceClass) {
        String name = getSystemServiceName(serviceClass);
        return name == null ? null : (T) getSystemService(name);
    }

    public final String getString(int resId) {
        return getResources().getString(resId);
    }

    public final String getString(int resId, Object... formatArgs) {
        return getResources().getString(resId, formatArgs);
    }

    public final CharSequence getText(int resId) {
        return getResources().getText(resId);
    }

    public Looper getMainLooper() {
        return Looper.getMainLooper();
    }

    public Executor getMainExecutor() {
        android.os.Handler main = new android.os.Handler(getMainLooper());
        return main::post;
    }

    public int checkSelfPermission(String permission) {
        return PackageManager.PERMISSION_DENIED;
    }
}
