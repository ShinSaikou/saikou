package android.view;

import android.content.Context;
import java.util.ArrayList;
import java.util.List;

public abstract class ViewGroup extends View implements ViewParent {
    private final List<View> children = new ArrayList<>();
    private OnHierarchyChangeListener listener;

    public interface OnHierarchyChangeListener {
        void onChildViewAdded(View parent, View child);

        void onChildViewRemoved(View parent, View child);
    }

    public ViewGroup(Context context) {
        super(context);
    }

    public void addView(View child) {
        addView(child, child.getLayoutParams());
    }

    public void addView(View child, int width, int height) {
        addView(child, new LayoutParams(width, height));
    }

    public void addView(View child, LayoutParams params) {
        if (child.parent != null) throw new IllegalStateException("The specified child already has a parent.");
        if (params != null) child.setLayoutParams(params);
        child.parent = this;
        children.add(child);
        if (listener != null) listener.onChildViewAdded(this, child);
    }

    public void removeView(View view) {
        if (!children.remove(view)) return;
        view.parent = null;
        if (listener != null) listener.onChildViewRemoved(this, view);
    }

    public void removeAllViews() {
        for (View child : List.copyOf(children)) removeView(child);
    }

    public int getChildCount() {
        return children.size();
    }

    public View getChildAt(int index) {
        return index >= 0 && index < children.size() ? children.get(index) : null;
    }

    public void setOnHierarchyChangeListener(OnHierarchyChangeListener listener) {
        this.listener = listener;
    }

    @Override
    View find(int id) {
        View own = super.find(id);
        for (int i = 0; own == null && i < children.size(); i++) own = children.get(i).find(id);
        return own;
    }

    public static class LayoutParams {
        public static final int MATCH_PARENT = -1;
        public static final int WRAP_CONTENT = -2;

        public int width;
        public int height;

        public LayoutParams(int width, int height) {
            this.width = width;
            this.height = height;
        }
    }

    public static class MarginLayoutParams extends LayoutParams {
        public int leftMargin;
        public int topMargin;
        public int rightMargin;
        public int bottomMargin;

        public MarginLayoutParams(int width, int height) {
            super(width, height);
        }

        public void setMargins(int left, int top, int right, int bottom) {
            leftMargin = left;
            topMargin = top;
            rightMargin = right;
            bottomMargin = bottom;
        }

        public void setMarginStart(int start) {
            leftMargin = start;
        }

        public void setMarginEnd(int end) {
            rightMargin = end;
        }
    }
}
