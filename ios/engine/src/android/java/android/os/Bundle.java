package android.os;

import java.io.Serializable;
import java.util.ArrayList;

public final class Bundle extends BaseBundle implements Cloneable, Parcelable {
    public static final Bundle EMPTY = new Bundle();

    public Bundle() {
    }

    public Bundle(int capacity) {
    }

    public Bundle(Bundle other) {
        putAll(other);
    }

    public void putAll(Bundle other) {
        map.putAll(other.map);
    }

    public void putFloat(String key, float value) {
        map.put(key, value);
    }

    public float getFloat(String key) {
        return getFloat(key, 0f);
    }

    public float getFloat(String key, float fallback) {
        return map.get(key) instanceof Float value ? value : fallback;
    }

    public void putCharSequence(String key, CharSequence value) {
        map.put(key, value);
    }

    public CharSequence getCharSequence(String key) {
        return map.get(key) instanceof CharSequence value ? value : null;
    }

    public void putBundle(String key, Bundle value) {
        map.put(key, value);
    }

    public Bundle getBundle(String key) {
        return map.get(key) instanceof Bundle value ? value : null;
    }

    public void putByteArray(String key, byte[] value) {
        map.put(key, value);
    }

    public byte[] getByteArray(String key) {
        return map.get(key) instanceof byte[] value ? value : null;
    }

    public void putSerializable(String key, Serializable value) {
        map.put(key, value);
    }

    public Serializable getSerializable(String key) {
        return map.get(key) instanceof Serializable value ? value : null;
    }

    public void putParcelable(String key, Parcelable value) {
        map.put(key, value);
    }

    @SuppressWarnings("unchecked")
    public <T extends Parcelable> T getParcelable(String key) {
        return map.get(key) instanceof Parcelable value ? (T) value : null;
    }

    public void putStringArrayList(String key, ArrayList<String> value) {
        map.put(key, value);
    }

    @SuppressWarnings("unchecked")
    public ArrayList<String> getStringArrayList(String key) {
        return map.get(key) instanceof ArrayList<?> value ? (ArrayList<String>) value : null;
    }

    @Override
    public Object clone() {
        return new Bundle(this);
    }

    @Override
    public int describeContents() {
        return 0;
    }

    @Override
    public void writeToParcel(Parcel dest, int flags) {
        throw new UnsupportedOperationException("Nothing leaves this process");
    }
}
