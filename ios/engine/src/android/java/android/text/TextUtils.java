package android.text;

import java.util.Iterator;

public class TextUtils {
    private TextUtils() {
    }

    public static boolean isEmpty(CharSequence str) {
        return str == null || str.length() == 0;
    }

    public static boolean equals(CharSequence a, CharSequence b) {
        return a == b || a != null && b != null && a.toString().contentEquals(b);
    }

    public static boolean isDigitsOnly(CharSequence str) {
        return str.chars().allMatch(Character::isDigit);
    }

    public static String join(CharSequence delimiter, Object[] tokens) {
        return join(delimiter, java.util.Arrays.asList(tokens));
    }

    public static String join(CharSequence delimiter, Iterable<?> tokens) {
        StringBuilder joined = new StringBuilder();
        for (Iterator<?> it = tokens.iterator(); it.hasNext(); ) {
            joined.append(it.next());
            if (it.hasNext()) joined.append(delimiter);
        }
        return joined.toString();
    }

    public static String htmlEncode(String s) {
        return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("'", "&#39;").replace("\"", "&quot;");
    }

    public static int getTrimmedLength(CharSequence s) {
        return s.toString().trim().length();
    }
}
