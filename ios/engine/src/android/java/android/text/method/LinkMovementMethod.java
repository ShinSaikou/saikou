package android.text.method;

public class LinkMovementMethod implements MovementMethod {
    private static final LinkMovementMethod SHARED = new LinkMovementMethod();

    public static MovementMethod getInstance() {
        return SHARED;
    }
}
