package android.text.method;

public class PasswordTransformationMethod implements TransformationMethod {
    private static final PasswordTransformationMethod SHARED = new PasswordTransformationMethod();

    public static PasswordTransformationMethod getInstance() {
        return SHARED;
    }
}
