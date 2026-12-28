package android.webkit;

import com.shinsaikou.engine.Platform;

/** One cookie jar for every source, kept on disk by the engine. */
public abstract class CookieManager {
    public static CookieManager getInstance() {
        return Platform.cookies;
    }

    public abstract void setCookie(String url, String value);

    public abstract String getCookie(String url);

    public abstract boolean hasCookies();

    public abstract void removeAllCookies(ValueCallback<Boolean> callback);

    public abstract void removeSessionCookies(ValueCallback<Boolean> callback);

    public abstract void flush();

    public void setCookie(String url, String value, ValueCallback<Boolean> callback) {
        setCookie(url, value);
        if (callback != null) callback.onReceiveValue(true);
    }

    public void removeAllCookie() {
        removeAllCookies(null);
    }

    public void removeSessionCookie() {
        removeSessionCookies(null);
    }

    public void setAcceptCookie(boolean accept) {
    }

    public boolean acceptCookie() {
        return true;
    }

    public void setAcceptThirdPartyCookies(WebView webview, boolean accept) {
    }

    public boolean acceptThirdPartyCookies(WebView webview) {
        return true;
    }
}
