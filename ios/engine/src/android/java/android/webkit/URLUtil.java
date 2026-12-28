package android.webkit;

public final class URLUtil {
    private URLUtil() {
    }

    public static boolean isHttpUrl(String url) {
        return starts(url, "http://");
    }

    public static boolean isHttpsUrl(String url) {
        return starts(url, "https://");
    }

    public static boolean isNetworkUrl(String url) {
        return isHttpUrl(url) || isHttpsUrl(url);
    }

    public static boolean isValidUrl(String url) {
        return isNetworkUrl(url) || starts(url, "file:") || starts(url, "about:") || starts(url, "data:")
            || starts(url, "javascript:") || starts(url, "content:");
    }

    private static boolean starts(String url, String scheme) {
        return url != null && url.length() > scheme.length() - 1 && url.regionMatches(true, 0, scheme, 0, scheme.length());
    }
}
