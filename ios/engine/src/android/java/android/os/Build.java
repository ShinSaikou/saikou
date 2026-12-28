package android.os;

/** What extensions are told they run on: a current phone, as their requests to a site describe one. */
public class Build {
    public static final String BRAND = "google";
    public static final String MANUFACTURER = "Google";
    public static final String MODEL = "Pixel 8";
    public static final String DEVICE = "shiba";
    public static final String PRODUCT = "shiba";
    public static final String BOARD = "shiba";
    public static final String HARDWARE = "shiba";
    public static final String ID = "AP2A.240905.003";
    public static final String DISPLAY = ID;
    public static final String TYPE = "user";
    public static final String TAGS = "release-keys";
    public static final String HOST = "localhost";
    public static final String USER = "android-build";
    public static final String BOOTLOADER = "unknown";
    public static final String SERIAL = "unknown";
    public static final String FINGERPRINT = "google/shiba/shiba:14/AP2A.240905.003/12231197:user/release-keys";
    public static final long TIME = 1_725_494_400_000L;
    public static final String CPU_ABI = "arm64-v8a";
    public static final String CPU_ABI2 = "";
    public static final String[] SUPPORTED_ABIS = {"arm64-v8a"};
    public static final String[] SUPPORTED_64_BIT_ABIS = {"arm64-v8a"};
    public static final String[] SUPPORTED_32_BIT_ABIS = {};

    public static String getRadioVersion() {
        return null;
    }

    public static class VERSION {
        public static final int SDK_INT = VERSION_CODES.UPSIDE_DOWN_CAKE;
        public static final String SDK = "34";
        public static final String RELEASE = "14";
        public static final String RELEASE_OR_CODENAME = "14";
        public static final String CODENAME = "REL";
        public static final String INCREMENTAL = "12231197";
        public static final String SECURITY_PATCH = "2024-09-05";
        public static final String BASE_OS = "";
        public static final int PREVIEW_SDK_INT = 0;
    }

    public static class VERSION_CODES {
        public static final int LOLLIPOP = 21;
        public static final int LOLLIPOP_MR1 = 22;
        public static final int M = 23;
        public static final int N = 24;
        public static final int N_MR1 = 25;
        public static final int O = 26;
        public static final int O_MR1 = 27;
        public static final int P = 28;
        public static final int Q = 29;
        public static final int R = 30;
        public static final int S = 31;
        public static final int S_V2 = 32;
        public static final int TIRAMISU = 33;
        public static final int UPSIDE_DOWN_CAKE = 34;
        public static final int VANILLA_ICE_CREAM = 35;
        public static final int BAKLAVA = 36;
    }
}
