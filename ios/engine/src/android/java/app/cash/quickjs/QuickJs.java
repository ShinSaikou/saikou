package app.cash.quickjs;

import com.shinsaikou.engine.Platform;
import java.io.Closeable;
import java.nio.charset.StandardCharsets;

/**
 * Runs scripts in the phone's own JavaScript engine, under the interface extensions know. A result
 * arrives as a string, a number, a boolean, null, or an array of these.
 */
public final class QuickJs implements Closeable {
    private Platform.Script script;

    private QuickJs(Platform.Script script) {
        this.script = script;
    }

    public static QuickJs create() {
        return new QuickJs(Platform.scripts.open());
    }

    public Object evaluate(String script) {
        return evaluate(script, "?");
    }

    public synchronized Object evaluate(String script, String fileName) {
        if (this.script == null) throw new IllegalStateException("QuickJs instance was closed");
        return this.script.evaluate(script, fileName);
    }

    /** There is no bytecode to hand out, so a compiled script is its own text. */
    public byte[] compile(String sourceCode, String fileName) {
        return sourceCode.getBytes(StandardCharsets.UTF_8);
    }

    public Object execute(byte[] bytecode) {
        return evaluate(new String(bytecode, StandardCharsets.UTF_8));
    }

    public <T> void set(String name, Class<T> type, T object) {
        throw new UnsupportedOperationException("A script can't call back into an extension here");
    }

    public <T> T get(String name, Class<T> type) {
        throw new UnsupportedOperationException("A script's objects can't be called from an extension here");
    }

    @Override
    public synchronized void close() {
        if (script != null) script.close();
        script = null;
    }
}
