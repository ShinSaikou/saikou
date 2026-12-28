package dalvik.system;

import java.io.IOException;
import java.net.URL;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.List;

/** Java's own classes first, then this loader's file, then the parent. */
public final class DelegateLastClassLoader extends PathClassLoader {
    private static final ClassLoader JAVA = ClassLoader.getPlatformClassLoader();

    static {
        registerAsParallelCapable();
    }

    public DelegateLastClassLoader(String dexPath, ClassLoader parent) {
        super(dexPath, parent);
    }

    public DelegateLastClassLoader(String dexPath, String librarySearchPath, ClassLoader parent) {
        super(dexPath, librarySearchPath, parent);
    }

    @Override
    protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
        synchronized (getClassLoadingLock(name)) {
            Class<?> loaded = findLoadedClass(name);
            if (loaded != null) return loaded;
            if (name.startsWith("java.") || name.startsWith("javax.")) {
                try {
                    return JAVA.loadClass(name);
                } catch (ClassNotFoundException ignored) {
                    // javax.annotation and the like, which an extension may carry itself.
                }
            }
            try {
                return findClass(name);
            } catch (ClassNotFoundException own) {
                try {
                    return getParent().loadClass(name);
                } catch (ClassNotFoundException ignored) {
                    throw own;
                }
            }
        }
    }

    @Override
    public URL getResource(String name) {
        URL own = findResource(name);
        return own != null ? own : getParent().getResource(name);
    }

    @Override
    public Enumeration<URL> getResources(String name) throws IOException {
        List<URL> all = new ArrayList<>(Collections.list(findResources(name)));
        all.addAll(Collections.list(getParent().getResources(name)));
        return Collections.enumeration(all);
    }
}
