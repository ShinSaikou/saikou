package android.webkit;

import android.content.Context;
import android.content.pm.PackageInfo;
import android.view.MotionEvent;
import android.widget.FrameLayout;
import java.util.Map;

/**
 * Named by sources that run a page to get at its images. The engine has no browser of its own, so
 * making one fails with a sentence the reader can be shown.
 */
public class WebView extends FrameLayout {
    public static final String MISSING = "This source needs a web page to run, which Saikou can't do on iOS yet";

    public abstract static class VisualStateCallback {
        public abstract void onComplete(long requestId);
    }

    public WebView(Context context) {
        super(context);
        throw new UnsupportedOperationException(MISSING);
    }

    private static UnsupportedOperationException missing() {
        return new UnsupportedOperationException(MISSING);
    }

    public static PackageInfo getCurrentWebViewPackage() {
        return null;
    }

    public static ClassLoader getWebViewClassLoader() {
        return WebView.class.getClassLoader();
    }

    public static void setWebContentsDebuggingEnabled(boolean enabled) {
    }

    public WebSettings getSettings() {
        throw missing();
    }

    public void setWebViewClient(WebViewClient client) {
        throw missing();
    }

    public void setWebChromeClient(WebChromeClient client) {
        throw missing();
    }

    public void addJavascriptInterface(Object object, String name) {
        throw missing();
    }

    public void removeJavascriptInterface(String name) {
        throw missing();
    }

    public void evaluateJavascript(String script, ValueCallback<String> resultCallback) {
        throw missing();
    }

    public void loadUrl(String url) {
        throw missing();
    }

    public void loadUrl(String url, Map<String, String> additionalHttpHeaders) {
        throw missing();
    }

    public void loadData(String data, String mimeType, String encoding) {
        throw missing();
    }

    public void loadDataWithBaseURL(String baseUrl, String data, String mimeType, String encoding, String historyUrl) {
        throw missing();
    }

    public void postVisualStateCallback(long requestId, VisualStateCallback callback) {
        throw missing();
    }

    public boolean dispatchTouchEvent(MotionEvent event) {
        throw missing();
    }

    public String getUrl() {
        throw missing();
    }

    public String getTitle() {
        throw missing();
    }

    public void reload() {
        throw missing();
    }

    public void stopLoading() {
    }

    public void clearCache(boolean includeDiskFiles) {
    }

    public void clearHistory() {
    }

    public void destroy() {
    }
}
