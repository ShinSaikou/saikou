package dalvik.system;

import com.shinsaikou.engine.Platform;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.net.MalformedURLException;
import java.net.URL;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.List;
import java.util.jar.JarFile;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Loads an extension's file. The path is a jar as it was published, or an APK, whose classes the
 * engine has turned into a jar; {@link Platform.ClassPaths} says which files to read for it.
 *
 * <p>The files stay open as long as the loader lives. An update moves a new file into the old one's
 * place, and the classes that are running go on reading the one they came from. The signature was
 * checked before the file got here, and is not checked again for every class.
 */
public class BaseDexClassLoader extends ClassLoader {
    static {
        registerAsParallelCapable();
    }

    private final String dexPath;
    private final List<ZipFile> files = new ArrayList<>();

    public BaseDexClassLoader(String dexPath, File optimizedDirectory, String librarySearchPath, ClassLoader parent) {
        super(parent);
        this.dexPath = dexPath;
        try {
            for (File file : Platform.classPaths.of(dexPath)) files.add(new JarFile(file, false));
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    private InputStream open(String name) throws IOException {
        for (ZipFile file : files) {
            ZipEntry entry = file.getEntry(name);
            if (entry != null) return file.getInputStream(entry);
        }
        return null;
    }

    @Override
    protected Class<?> findClass(String name) throws ClassNotFoundException {
        try (InputStream input = open(name.replace('.', '/') + ".class")) {
            if (input == null) throw new ClassNotFoundException(name);
            byte[] code = input.readAllBytes();
            return defineClass(name, code, 0, code.length);
        } catch (IOException e) {
            throw new ClassNotFoundException(name, e);
        }
    }

    @Override
    protected URL findResource(String name) {
        Enumeration<URL> found = findResources(name);
        return found.hasMoreElements() ? found.nextElement() : null;
    }

    @Override
    protected Enumeration<URL> findResources(String name) {
        List<URL> found = new ArrayList<>();
        for (ZipFile file : files) {
            if (file.getEntry(name) == null) continue;
            try {
                found.add(new URL("jar:" + new File(file.getName()).toURI() + "!/" + name));
            } catch (MalformedURLException e) {
                throw new IllegalArgumentException(name, e);
            }
        }
        return Collections.enumeration(found);
    }

    @Override
    public InputStream getResourceAsStream(String name) {
        try {
            // The parent's come first, as they do for getResource.
            URL found = getResource(name);
            if (found == null) return null;
            URL own = findResource(name);
            return own != null && own.toString().equals(found.toString()) ? open(name) : found.openStream();
        } catch (IOException e) {
            return null;
        }
    }

    @Override
    public String toString() {
        return getClass().getSimpleName() + "[" + dexPath + "]";
    }
}
