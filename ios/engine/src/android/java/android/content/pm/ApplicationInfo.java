package android.content.pm;

public class ApplicationInfo extends PackageItemInfo {
    public static final int FLAG_DEBUGGABLE = 2;

    public String sourceDir;
    public String publicSourceDir;
    public String dataDir;
    public String nativeLibraryDir;
    public String processName;
    public String className;
    public int flags;
    public int minSdkVersion;
    public int targetSdkVersion;
    public boolean enabled = true;
}
