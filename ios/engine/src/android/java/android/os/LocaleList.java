package android.os;

import java.util.Arrays;
import java.util.Locale;
import java.util.stream.Collectors;

public final class LocaleList {
    private final Locale[] locales;

    public LocaleList(Locale... locales) {
        this.locales = locales.clone();
    }

    public static LocaleList getDefault() {
        return new LocaleList(Locale.getDefault());
    }

    public static LocaleList getAdjustedDefault() {
        return getDefault();
    }

    public static LocaleList getEmptyLocaleList() {
        return new LocaleList();
    }

    public static LocaleList forLanguageTags(String tags) {
        if (tags == null || tags.isEmpty()) return new LocaleList();
        return new LocaleList(Arrays.stream(tags.split(",")).map(Locale::forLanguageTag).toArray(Locale[]::new));
    }

    public Locale get(int index) {
        return index >= 0 && index < locales.length ? locales[index] : null;
    }

    public int size() {
        return locales.length;
    }

    public boolean isEmpty() {
        return locales.length == 0;
    }

    public int indexOf(Locale locale) {
        return Arrays.asList(locales).indexOf(locale);
    }

    public String toLanguageTags() {
        return Arrays.stream(locales).map(Locale::toLanguageTag).collect(Collectors.joining(","));
    }

    @Override
    public boolean equals(Object other) {
        return other instanceof LocaleList list && Arrays.equals(locales, list.locales);
    }

    @Override
    public int hashCode() {
        return Arrays.hashCode(locales);
    }

    @Override
    public String toString() {
        return Arrays.toString(locales);
    }
}
