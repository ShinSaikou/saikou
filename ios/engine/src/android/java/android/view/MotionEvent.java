package android.view;

/** Only named: nothing here is touched. */
public final class MotionEvent {
    public static final int ACTION_DOWN = 0;
    public static final int ACTION_UP = 1;
    public static final int ACTION_MOVE = 2;

    private MotionEvent() {
    }

    public static final class PointerCoords {
        public float x;
        public float y;
        public float pressure;
        public float size;
    }

    public static final class PointerProperties {
        public int id;
        public int toolType;
    }

    public void recycle() {
    }
}
