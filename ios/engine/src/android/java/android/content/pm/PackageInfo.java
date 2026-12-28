package android.content.pm;

public class PackageInfo {
    public String packageName;
    public String versionName;
    public int versionCode;
    public ApplicationInfo applicationInfo;
    public FeatureInfo[] reqFeatures;
    public Signature[] signatures;
    public SigningInfo signingInfo;

    public long getLongVersionCode() {
        return versionCode;
    }

    public void setLongVersionCode(long longVersionCode) {
        versionCode = (int) longVersionCode;
    }
}
