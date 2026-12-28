package android.net;

import android.os.Parcel;
import android.os.Parcelable;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/**
 * An address in its parts, as lenient as Android's: anything parses, and a part that isn't there is
 * null.
 */
public final class Uri implements Parcelable, Comparable<Uri> {
    public static final Uri EMPTY = new Uri("");
    private static final String UNRESERVED = "_-!.~'()*";

    private final String text;
    private final String scheme;
    private final String authority;
    private final String path;
    private final String query;
    private final String fragment;

    private Uri(String text) {
        this.text = text;
        int hash = text.indexOf('#');
        String rest = hash < 0 ? text : text.substring(0, hash);
        fragment = hash < 0 ? null : text.substring(hash + 1);
        int colon = rest.indexOf(':');
        boolean absolute = colon > 0 && rest.substring(0, colon).chars().noneMatch(c -> c == '/' || c == '?');
        scheme = absolute ? rest.substring(0, colon) : null;
        if (absolute) rest = rest.substring(colon + 1);
        if (absolute && !rest.startsWith("/")) {
            // mailto:someone, data:..., about:blank
            authority = null;
            path = null;
            query = null;
            return;
        }
        int mark = rest.indexOf('?');
        query = mark < 0 ? null : rest.substring(mark + 1);
        if (mark >= 0) rest = rest.substring(0, mark);
        if (rest.startsWith("//")) {
            int slash = rest.indexOf('/', 2);
            authority = slash < 0 ? rest.substring(2) : rest.substring(2, slash);
            path = slash < 0 ? "" : rest.substring(slash);
        } else {
            authority = null;
            path = rest;
        }
    }

    public static Uri parse(String uriString) {
        return new Uri(uriString);
    }

    public static Uri fromFile(File file) {
        return new Uri("file://" + encode(file.getAbsolutePath(), "/"));
    }

    public static Uri fromParts(String scheme, String ssp, String fragment) {
        return new Uri(scheme + ":" + encode(ssp) + (fragment == null ? "" : "#" + encode(fragment)));
    }

    public static Uri withAppendedPath(Uri baseUri, String pathSegment) {
        return baseUri.buildUpon().appendEncodedPath(pathSegment).build();
    }

    public static String encode(String s) {
        return encode(s, null);
    }

    public static String encode(String s, String allow) {
        if (s == null) return null;
        StringBuilder out = null;
        for (int i = 0; i < s.length(); ) {
            int c = s.codePointAt(i);
            int next = i + Character.charCount(c);
            boolean plain = c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9'
                || UNRESERVED.indexOf(c) >= 0 || allow != null && allow.indexOf(c) >= 0;
            if (plain) {
                if (out != null) out.append((char) c);
            } else {
                if (out == null) out = new StringBuilder(s.length() + 16).append(s, 0, i);
                for (byte b : s.substring(i, next).getBytes(StandardCharsets.UTF_8)) {
                    out.append('%').append(Character.toUpperCase(Character.forDigit(b >> 4 & 15, 16)))
                        .append(Character.toUpperCase(Character.forDigit(b & 15, 16)));
                }
            }
            i = next;
        }
        return out == null ? s : out.toString();
    }

    public static String decode(String s) {
        return decode(s, false);
    }

    private static String decode(String s, boolean plusIsSpace) {
        if (s == null || s.indexOf('%') < 0 && !(plusIsSpace && s.indexOf('+') >= 0)) return s;
        ByteArrayOutputStream out = new ByteArrayOutputStream(s.length());
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            int high = c == '%' && i + 2 < s.length() ? Character.digit(s.charAt(i + 1), 16) : -1;
            int low = high < 0 ? -1 : Character.digit(s.charAt(i + 2), 16);
            if (low >= 0) {
                out.write(high << 4 | low);
                i += 2;
            } else if (c == '+' && plusIsSpace) {
                out.write(' ');
            } else {
                int end = Character.isHighSurrogate(c) && i + 1 < s.length() ? i + 2 : i + 1;
                byte[] bytes = s.substring(i, end).getBytes(StandardCharsets.UTF_8);
                out.write(bytes, 0, bytes.length);
                i = end - 1;
            }
        }
        return out.toString(StandardCharsets.UTF_8);
    }

    public boolean isAbsolute() {
        return scheme != null;
    }

    public boolean isRelative() {
        return scheme == null;
    }

    public boolean isHierarchical() {
        return path != null;
    }

    public boolean isOpaque() {
        return path == null;
    }

    public String getScheme() {
        return scheme;
    }

    public String getEncodedSchemeSpecificPart() {
        String rest = fragment == null ? text : text.substring(0, text.indexOf('#'));
        return scheme == null ? rest : rest.substring(scheme.length() + 1);
    }

    public String getSchemeSpecificPart() {
        return decode(getEncodedSchemeSpecificPart());
    }

    public String getEncodedAuthority() {
        return authority;
    }

    public String getAuthority() {
        return decode(authority);
    }

    public String getEncodedUserInfo() {
        int at = authority == null ? -1 : authority.lastIndexOf('@');
        return at < 0 ? null : authority.substring(0, at);
    }

    public String getUserInfo() {
        return decode(getEncodedUserInfo());
    }

    private String hostAndPort() {
        return authority == null ? null : authority.substring(authority.lastIndexOf('@') + 1);
    }

    private static int portMark(String hostAndPort) {
        int colon = hostAndPort.lastIndexOf(':');
        return colon > hostAndPort.lastIndexOf(']') ? colon : -1;
    }

    public String getHost() {
        String all = hostAndPort();
        if (all == null) return null;
        int colon = portMark(all);
        return decode(colon < 0 ? all : all.substring(0, colon));
    }

    public int getPort() {
        String all = hostAndPort();
        int colon = all == null ? -1 : portMark(all);
        if (colon < 0) return -1;
        try {
            return Integer.parseInt(all.substring(colon + 1));
        } catch (NumberFormatException e) {
            return -1;
        }
    }

    public String getEncodedPath() {
        return path;
    }

    public String getPath() {
        return decode(path);
    }

    public List<String> getPathSegments() {
        List<String> segments = new ArrayList<>();
        if (path != null) {
            for (String part : path.split("/")) if (!part.isEmpty()) segments.add(decode(part));
        }
        return Collections.unmodifiableList(segments);
    }

    public String getLastPathSegment() {
        List<String> segments = getPathSegments();
        return segments.isEmpty() ? null : segments.get(segments.size() - 1);
    }

    public String getEncodedQuery() {
        return query;
    }

    public String getQuery() {
        return decode(query);
    }

    public String getEncodedFragment() {
        return fragment;
    }

    public String getFragment() {
        return decode(fragment);
    }

    private void requireHierarchical() {
        if (isOpaque()) throw new UnsupportedOperationException("This isn't a hierarchical URI.");
    }

    public Set<String> getQueryParameterNames() {
        requireHierarchical();
        Set<String> names = new LinkedHashSet<>();
        if (query != null && !query.isEmpty()) {
            for (String part : query.split("&")) names.add(decode(part.split("=", 2)[0]));
        }
        return Collections.unmodifiableSet(names);
    }

    public List<String> getQueryParameters(String key) {
        requireHierarchical();
        if (key == null) throw new NullPointerException("key");
        List<String> values = new ArrayList<>();
        if (query != null) {
            for (String part : query.split("&")) {
                String[] pair = part.split("=", 2);
                if (key.equals(decode(pair[0]))) values.add(pair.length < 2 ? "" : decode(pair[1]));
            }
        }
        return Collections.unmodifiableList(values);
    }

    public String getQueryParameter(String key) {
        requireHierarchical();
        if (key == null) throw new NullPointerException("key");
        if (query == null) return null;
        for (String part : query.split("&")) {
            String[] pair = part.split("=", 2);
            if (key.equals(decode(pair[0]))) return pair.length < 2 ? "" : decode(pair[1], true);
        }
        return null;
    }

    public boolean getBooleanQueryParameter(String key, boolean defaultValue) {
        String value = getQueryParameter(key);
        return value == null ? defaultValue : !value.equalsIgnoreCase("false") && !value.equals("0");
    }

    public Uri normalizeScheme() {
        return scheme == null ? this : new Uri(scheme.toLowerCase(java.util.Locale.ROOT) + text.substring(scheme.length()));
    }

    public Builder buildUpon() {
        Builder builder = new Builder();
        builder.scheme = scheme;
        builder.opaque = isOpaque() ? getEncodedSchemeSpecificPart() : null;
        builder.authority = authority;
        builder.path = path;
        builder.query = query;
        builder.fragment = fragment;
        return builder;
    }

    @Override
    public int compareTo(Uri other) {
        return text.compareTo(other.text);
    }

    @Override
    public boolean equals(Object other) {
        return other instanceof Uri uri && text.equals(uri.text);
    }

    @Override
    public int hashCode() {
        return text.hashCode();
    }

    @Override
    public String toString() {
        return text;
    }

    @Override
    public int describeContents() {
        return 0;
    }

    @Override
    public void writeToParcel(Parcel dest, int flags) {
        throw new UnsupportedOperationException("Nothing leaves this process");
    }

    public static final class Builder {
        private String scheme;
        private String opaque;
        private String authority;
        private String path;
        private String query;
        private String fragment;

        public Builder scheme(String scheme) {
            this.scheme = scheme;
            return this;
        }

        public Builder opaquePart(String opaquePart) {
            opaque = encode(opaquePart);
            return this;
        }

        public Builder encodedOpaquePart(String opaquePart) {
            opaque = opaquePart;
            return this;
        }

        public Builder authority(String authority) {
            return encodedAuthority(encode(authority, "@:[]"));
        }

        public Builder encodedAuthority(String authority) {
            opaque = null;
            this.authority = authority;
            return this;
        }

        public Builder path(String path) {
            return encodedPath(encode(path, "/"));
        }

        public Builder encodedPath(String path) {
            opaque = null;
            this.path = path;
            return this;
        }

        public Builder appendPath(String newSegment) {
            return appendEncodedPath(encode(newSegment));
        }

        public Builder appendEncodedPath(String newSegment) {
            opaque = null;
            String base = path == null ? "" : path;
            String tail = newSegment == null ? "" : newSegment.startsWith("/") ? newSegment.substring(1) : newSegment;
            path = base.endsWith("/") ? base + tail : base + "/" + tail;
            return this;
        }

        public Builder query(String query) {
            return encodedQuery(encode(query, "&="));
        }

        public Builder encodedQuery(String query) {
            opaque = null;
            this.query = query;
            return this;
        }

        public Builder clearQuery() {
            return encodedQuery(null);
        }

        public Builder appendQueryParameter(String key, String value) {
            String pair = encode(key) + "=" + encode(String.valueOf(value));
            return encodedQuery(query == null || query.isEmpty() ? pair : query + "&" + pair);
        }

        public Builder fragment(String fragment) {
            return encodedFragment(encode(fragment));
        }

        public Builder encodedFragment(String fragment) {
            this.fragment = fragment;
            return this;
        }

        public Uri build() {
            return new Uri(toString());
        }

        @Override
        public String toString() {
            StringBuilder out = new StringBuilder();
            if (scheme != null) out.append(scheme).append(':');
            if (opaque != null) {
                out.append(opaque);
            } else {
                if (authority != null) out.append("//").append(authority);
                String shown = path == null ? "" : path;
                if (!shown.isEmpty() && !shown.startsWith("/") && (scheme != null || authority != null)) out.append('/');
                out.append(shown);
                if (query != null) out.append('?').append(query);
            }
            if (fragment != null) out.append('#').append(fragment);
            return out.toString();
        }
    }
}
