package android.app;

public class ActivityManager {
    public static class MemoryInfo {
        public long availMem;
        public long totalMem;
        public long threshold;
        public boolean lowMemory;
    }

    public void getMemoryInfo(MemoryInfo outInfo) {
        Runtime runtime = Runtime.getRuntime();
        outInfo.totalMem = runtime.maxMemory();
        outInfo.availMem = runtime.maxMemory() - runtime.totalMemory() + runtime.freeMemory();
        outInfo.threshold = runtime.maxMemory() / 8;
        outInfo.lowMemory = outInfo.availMem < outInfo.threshold;
    }

    public int getMemoryClass() {
        return (int) (Runtime.getRuntime().maxMemory() >> 20);
    }

    public boolean isLowRamDevice() {
        return false;
    }
}
