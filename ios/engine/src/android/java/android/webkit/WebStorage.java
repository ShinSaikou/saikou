package android.webkit;

public class WebStorage {
    private static final WebStorage SHARED = new WebStorage();

    public static WebStorage getInstance() {
        return SHARED;
    }

    public void deleteAllData() {
    }

    public void deleteOrigin(String origin) {
    }
}
