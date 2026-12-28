package android.content.pm;

import android.util.AndroidException;

public abstract class PackageManager {
    public static final int PERMISSION_GRANTED = 0;
    public static final int PERMISSION_DENIED = -1;
    public static final int GET_SIGNATURES = 0x40;
    public static final int GET_META_DATA = 0x80;
    public static final int GET_CONFIGURATIONS = 0x4000;
    public static final int GET_SIGNING_CERTIFICATES = 0x08000000;
    public static final String FEATURE_WEBVIEW = "android.software.webview";

    public abstract PackageInfo getPackageInfo(String packageName, int flags) throws NameNotFoundException;

    public abstract PackageInfo getPackageArchiveInfo(String archiveFilePath, int flags);

    public ApplicationInfo getApplicationInfo(String packageName, int flags) throws NameNotFoundException {
        return getPackageInfo(packageName, flags).applicationInfo;
    }

    public CharSequence getApplicationLabel(ApplicationInfo info) {
        return info.loadLabel(this);
    }

    public boolean hasSystemFeature(String featureName) {
        return false;
    }

    public static class NameNotFoundException extends AndroidException {
        public NameNotFoundException() {
        }

        public NameNotFoundException(String name) {
            super(name);
        }
    }
}
