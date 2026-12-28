package android.app;

import android.content.Context;
import android.content.ContextWrapper;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.Window;

/** The superclass of the link screens inside extensions. The app opens none of them. */
public class Activity extends ContextWrapper {
    private Intent intent;

    public Activity() {
        super(null);
    }

    protected void onCreate(Bundle savedInstanceState) {
    }

    protected void onStart() {
    }

    protected void onResume() {
    }

    protected void onPause() {
    }

    protected void onStop() {
    }

    protected void onDestroy() {
    }

    public Intent getIntent() {
        return intent;
    }

    public void setIntent(Intent newIntent) {
        intent = newIntent;
    }

    public void finish() {
    }

    public boolean isFinishing() {
        return true;
    }

    public boolean isDestroyed() {
        return true;
    }

    public final Application getApplication() {
        Context application = getApplicationContext();
        return application instanceof Application app ? app : null;
    }

    public Window getWindow() {
        return null;
    }

    public <T extends View> T findViewById(int id) {
        return null;
    }

    public void setContentView(View view) {
    }

    public final void runOnUiThread(Runnable action) {
        if (Looper.getMainLooper().isCurrentThread()) action.run();
        else new Handler(Looper.getMainLooper()).post(action);
    }
}
