package android.webkit;

import android.content.Context;
import com.shinsaikou.engine.Platform;

public abstract class WebSettings {
    public static final int MIXED_CONTENT_ALWAYS_ALLOW = 0;
    public static final int MIXED_CONTENT_NEVER_ALLOW = 1;
    public static final int MIXED_CONTENT_COMPATIBILITY_MODE = 2;
    public static final int LOAD_DEFAULT = -1;
    public static final int LOAD_NO_CACHE = 2;

    public static String getDefaultUserAgent(Context context) {
        return Platform.userAgent;
    }

    public abstract boolean getBlockNetworkImage();

    public abstract void setBlockNetworkImage(boolean flag);

    public abstract boolean getDomStorageEnabled();

    public abstract void setDomStorageEnabled(boolean flag);

    public abstract boolean getJavaScriptEnabled();

    public abstract void setJavaScriptEnabled(boolean flag);

    public abstract boolean getLoadWithOverviewMode();

    public abstract void setLoadWithOverviewMode(boolean overview);

    public abstract boolean getUseWideViewPort();

    public abstract void setUseWideViewPort(boolean use);

    public abstract int getMixedContentMode();

    public abstract void setMixedContentMode(int mode);

    public abstract String getUserAgentString();

    public abstract void setUserAgentString(String ua);

    public abstract void setCacheMode(int mode);

    public abstract void setDatabaseEnabled(boolean flag);

    public abstract void setJavaScriptCanOpenWindowsAutomatically(boolean flag);

    public abstract void setSupportMultipleWindows(boolean support);

    public abstract void setLoadsImagesAutomatically(boolean flag);

    public abstract void setMediaPlaybackRequiresUserGesture(boolean require);
}
