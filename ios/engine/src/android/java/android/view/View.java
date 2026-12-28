package android.view;

import android.content.Context;
import android.content.res.Resources;
import android.graphics.drawable.Drawable;
import android.os.Handler;
import android.os.Looper;

/** A view that is never drawn. It remembers its size and its parent, and posts to the main looper. */
public class View {
    public static final int VISIBLE = 0;
    public static final int INVISIBLE = 4;
    public static final int GONE = 8;

    private final Context context;
    private ViewGroup.LayoutParams layoutParams;
    private int id = -1;
    private int visibility = VISIBLE;
    private boolean enabled = true;
    private Object tag;
    private int measuredWidth;
    private int measuredHeight;
    private int left;
    private int top;
    private int right;
    private int bottom;
    ViewParent parent;

    public interface OnClickListener {
        void onClick(View v);
    }

    public interface OnLongClickListener {
        boolean onLongClick(View v);
    }

    public View(Context context) {
        this.context = context;
    }

    public final Context getContext() {
        return context;
    }

    public Resources getResources() {
        return context == null ? Resources.getSystem() : context.getResources();
    }

    public int getId() {
        return id;
    }

    public void setId(int id) {
        this.id = id;
    }

    public Object getTag() {
        return tag;
    }

    public void setTag(Object tag) {
        this.tag = tag;
    }

    @SuppressWarnings("unchecked")
    public final <T extends View> T findViewById(int id) {
        return (T) find(id);
    }

    View find(int id) {
        return id != -1 && id == this.id ? this : null;
    }

    public final ViewParent getParent() {
        return parent;
    }

    public View getRootView() {
        return parent instanceof View view ? view.getRootView() : this;
    }

    public ViewGroup.LayoutParams getLayoutParams() {
        return layoutParams;
    }

    public void setLayoutParams(ViewGroup.LayoutParams params) {
        layoutParams = params;
    }

    public final void measure(int widthMeasureSpec, int heightMeasureSpec) {
        onMeasure(widthMeasureSpec, heightMeasureSpec);
    }

    protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec));
    }

    protected final void setMeasuredDimension(int measuredWidth, int measuredHeight) {
        this.measuredWidth = measuredWidth;
        this.measuredHeight = measuredHeight;
    }

    public final int getMeasuredWidth() {
        return measuredWidth;
    }

    public final int getMeasuredHeight() {
        return measuredHeight;
    }

    public void layout(int l, int t, int r, int b) {
        left = l;
        top = t;
        right = r;
        bottom = b;
    }

    public final int getWidth() {
        return right - left;
    }

    public final int getHeight() {
        return bottom - top;
    }

    public final int getLeft() {
        return left;
    }

    public final int getTop() {
        return top;
    }

    public int getVisibility() {
        return visibility;
    }

    public void setVisibility(int visibility) {
        this.visibility = visibility;
    }

    public boolean isEnabled() {
        return enabled;
    }

    public void setEnabled(boolean enabled) {
        this.enabled = enabled;
    }

    public boolean post(Runnable action) {
        return postDelayed(action, 0);
    }

    public boolean postDelayed(Runnable action, long delayMillis) {
        return new Handler(Looper.getMainLooper()).postDelayed(action, delayMillis);
    }

    public void setOnClickListener(OnClickListener l) {
    }

    public void setOnLongClickListener(OnLongClickListener l) {
    }

    public void setPadding(int left, int top, int right, int bottom) {
    }

    public void setPaddingRelative(int start, int top, int end, int bottom) {
    }

    public int getPaddingTop() {
        return 0;
    }

    public int getPaddingBottom() {
        return 0;
    }

    public int getPaddingLeft() {
        return 0;
    }

    public int getPaddingRight() {
        return 0;
    }

    public int getPaddingStart() {
        return 0;
    }

    public int getPaddingEnd() {
        return 0;
    }

    public void setTranslationX(float translationX) {
    }

    public void setTranslationY(float translationY) {
    }

    public void setAlpha(float alpha) {
    }

    public void setBackgroundColor(int color) {
    }

    public void setBackground(Drawable background) {
    }

    public void setContentDescription(CharSequence contentDescription) {
    }

    public void setImportantForAccessibility(int mode) {
    }

    public void setFocusable(boolean focusable) {
    }

    public void setVerticalScrollBarEnabled(boolean enabled) {
    }

    public void setHorizontalScrollBarEnabled(boolean enabled) {
    }

    public void setLayerType(int layerType, android.graphics.Paint paint) {
    }

    public void invalidate() {
    }

    public void requestLayout() {
    }

    public static class MeasureSpec {
        private static final int MODE_MASK = 3 << 30;
        public static final int UNSPECIFIED = 0;
        public static final int EXACTLY = 1 << 30;
        public static final int AT_MOST = 2 << 30;

        public static int makeMeasureSpec(int size, int mode) {
            return size & ~MODE_MASK | mode & MODE_MASK;
        }

        public static int getMode(int measureSpec) {
            return measureSpec & MODE_MASK;
        }

        public static int getSize(int measureSpec) {
            return measureSpec & ~MODE_MASK;
        }
    }
}
