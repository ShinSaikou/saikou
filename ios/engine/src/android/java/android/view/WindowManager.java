package android.view;

public interface WindowManager {
    class LayoutParams extends ViewGroup.LayoutParams {
        public int x;
        public int y;
        public int type;
        public int flags;
        public int gravity;
        public int format;
        public float alpha = 1f;
        public float dimAmount = 1f;

        public LayoutParams() {
            super(MATCH_PARENT, MATCH_PARENT);
        }
    }
}
