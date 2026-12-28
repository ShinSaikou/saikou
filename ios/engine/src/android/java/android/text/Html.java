package android.text;

import org.jsoup.Jsoup;
import org.jsoup.nodes.Element;
import org.jsoup.nodes.Node;
import org.jsoup.nodes.TextNode;

/** Turns markup into the text it shows. Bold and links lose their look, and the words stay. */
public class Html {
    public static final int FROM_HTML_MODE_LEGACY = 0;
    public static final int FROM_HTML_MODE_COMPACT = 63;

    private Html() {
    }

    public static Spanned fromHtml(String source) {
        return fromHtml(source, FROM_HTML_MODE_LEGACY);
    }

    public static Spanned fromHtml(String source, int flags) {
        StringBuilder out = new StringBuilder();
        String gap = (flags & FROM_HTML_MODE_COMPACT) == FROM_HTML_MODE_COMPACT ? "\n" : "\n\n";
        for (Node node : Jsoup.parseBodyFragment(source).body().childNodes()) append(node, out, gap);
        return new SpannableString(out);
    }

    private static void append(Node node, StringBuilder out, String gap) {
        if (node instanceof TextNode text) {
            String words = text.getWholeText().replaceAll("[ \\t\\r\\n]+", " ");
            boolean fresh = out.length() == 0 || Character.isWhitespace(out.charAt(out.length() - 1));
            out.append(fresh ? words.replaceFirst("^ ", "") : words);
        } else if (node instanceof Element element) {
            switch (element.normalName()) {
                case "br" -> out.append('\n');
                case "script", "style", "head" -> { }
                case "p", "div", "ul", "ol", "li", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6" -> {
                    String space = element.normalName().equals("li") || element.normalName().equals("div") ? "\n" : gap;
                    part(out, space);
                    for (Node child : element.childNodes()) append(child, out, gap);
                    part(out, space);
                }
                default -> {
                    for (Node child : element.childNodes()) append(child, out, gap);
                }
            }
        }
    }

    private static void part(StringBuilder out, String gap) {
        int length = out.length();
        if (length == 0) return;
        int breaks = 0;
        while (breaks < length && out.charAt(length - 1 - breaks) == '\n') breaks++;
        for (int i = breaks; i < gap.length(); i++) out.append('\n');
    }

    public static String escapeHtml(CharSequence text) {
        StringBuilder out = new StringBuilder(text.length());
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c == '<') out.append("&lt;");
            else if (c == '>') out.append("&gt;");
            else if (c == '&') out.append("&amp;");
            else if (Character.isHighSurrogate(c) && i + 1 < text.length() && Character.isLowSurrogate(text.charAt(i + 1))) {
                out.append("&#").append(Character.toCodePoint(c, text.charAt(++i))).append(';');
            } else if (c > '~' || c < ' ') out.append("&#").append((int) c).append(';');
            else if (c == ' ') {
                while (i + 1 < text.length() && text.charAt(i + 1) == ' ') {
                    out.append("&nbsp;");
                    i++;
                }
                out.append(' ');
            } else out.append(c);
        }
        return out.toString();
    }
}
