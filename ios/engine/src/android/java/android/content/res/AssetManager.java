package android.content.res;

import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;

/** Reads `assets/` through a class loader. */
public final class AssetManager {
    private final ClassLoader loader;

    public AssetManager(ClassLoader loader) {
        this.loader = loader;
    }

    public InputStream open(String fileName) throws IOException {
        InputStream stream = loader.getResourceAsStream("assets/" + fileName);
        if (stream == null) throw new FileNotFoundException(fileName);
        return stream;
    }
}
