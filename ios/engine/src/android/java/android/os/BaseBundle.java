package android.os;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;

/** Named values. A value read as another type than it was put in as gives the default. */
public class BaseBundle {
    final Map<String, Object> map = new LinkedHashMap<>();

    BaseBundle() {
    }

    private <T> T typed(String key, Class<T> type, T fallback) {
        Object value = map.get(key);
        return type.isInstance(value) ? type.cast(value) : fallback;
    }

    public int size() {
        return map.size();
    }

    public boolean isEmpty() {
        return map.isEmpty();
    }

    public void clear() {
        map.clear();
    }

    public boolean containsKey(String key) {
        return map.containsKey(key);
    }

    public Object get(String key) {
        return map.get(key);
    }

    public void remove(String key) {
        map.remove(key);
    }

    public Set<String> keySet() {
        return map.keySet();
    }

    public void putBoolean(String key, boolean value) {
        map.put(key, value);
    }

    public void putInt(String key, int value) {
        map.put(key, value);
    }

    public void putLong(String key, long value) {
        map.put(key, value);
    }

    public void putDouble(String key, double value) {
        map.put(key, value);
    }

    public void putString(String key, String value) {
        map.put(key, value);
    }

    public void putStringArray(String key, String[] value) {
        map.put(key, value);
    }

    public void putIntArray(String key, int[] value) {
        map.put(key, value);
    }

    public boolean getBoolean(String key) {
        return getBoolean(key, false);
    }

    public boolean getBoolean(String key, boolean fallback) {
        return typed(key, Boolean.class, fallback);
    }

    public int getInt(String key) {
        return getInt(key, 0);
    }

    public int getInt(String key, int fallback) {
        return typed(key, Integer.class, fallback);
    }

    public long getLong(String key) {
        return getLong(key, 0);
    }

    public long getLong(String key, long fallback) {
        return typed(key, Long.class, fallback);
    }

    public double getDouble(String key) {
        return getDouble(key, 0);
    }

    public double getDouble(String key, double fallback) {
        return typed(key, Double.class, fallback);
    }

    public String getString(String key) {
        return getString(key, null);
    }

    public String getString(String key, String fallback) {
        return typed(key, String.class, fallback);
    }

    public String[] getStringArray(String key) {
        return typed(key, String[].class, null);
    }

    public int[] getIntArray(String key) {
        return typed(key, int[].class, null);
    }

    @Override
    public String toString() {
        return "Bundle" + map;
    }
}
