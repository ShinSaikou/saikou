package android.util;

import java.util.LinkedHashMap;
import java.util.Map;

/** Keeps the entries used most recently, up to a total size. */
public class LruCache<K, V> {
    private final LinkedHashMap<K, V> map = new LinkedHashMap<>(0, 0.75f, true);
    private int maxSize;
    private int size;

    public LruCache(int maxSize) {
        if (maxSize <= 0) throw new IllegalArgumentException("maxSize <= 0");
        this.maxSize = maxSize;
    }

    protected V create(K key) {
        return null;
    }

    protected int sizeOf(K key, V value) {
        return 1;
    }

    protected void entryRemoved(boolean evicted, K key, V oldValue, V newValue) {
    }

    public final V get(K key) {
        synchronized (this) {
            V value = map.get(key);
            if (value != null) return value;
        }
        V created = create(key);
        if (created != null) put(key, created);
        return created;
    }

    public final V put(K key, V value) {
        V previous;
        synchronized (this) {
            size += sizeOf(key, value);
            previous = map.put(key, value);
            if (previous != null) size -= sizeOf(key, previous);
        }
        if (previous != null) entryRemoved(false, key, previous, value);
        trimToSize(maxSize);
        return previous;
    }

    public final V remove(K key) {
        V previous;
        synchronized (this) {
            previous = map.remove(key);
            if (previous != null) size -= sizeOf(key, previous);
        }
        if (previous != null) entryRemoved(false, key, previous, null);
        return previous;
    }

    public void trimToSize(int maxSize) {
        while (true) {
            K key;
            V value;
            synchronized (this) {
                if (size <= maxSize || map.isEmpty()) return;
                Map.Entry<K, V> oldest = map.entrySet().iterator().next();
                key = oldest.getKey();
                value = oldest.getValue();
                map.remove(key);
                size -= sizeOf(key, value);
            }
            entryRemoved(true, key, value, null);
        }
    }

    public void resize(int maxSize) {
        synchronized (this) {
            this.maxSize = maxSize;
        }
        trimToSize(maxSize);
    }

    public final void evictAll() {
        trimToSize(-1);
    }

    public final synchronized int size() {
        return size;
    }

    public final synchronized int maxSize() {
        return maxSize;
    }

    public final synchronized Map<K, V> snapshot() {
        return new LinkedHashMap<>(map);
    }
}
