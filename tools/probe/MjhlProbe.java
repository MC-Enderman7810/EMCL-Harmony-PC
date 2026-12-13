/**
 * MJHL JVM 自检类（默认包，无依赖）。
 *
 * 用途：证明「鸿蒙进程里真的能创建 JVM 并执行字节码」，而不是只有 dlopen 成功。
 * 由 cpp/jvruntime.cpp 通过 JNI 调用 main()，System.out 被重定向到文件后读回展示。
 *
 * 编译（用 DevEco 自带的 JBR，目标 Java 8 字节码，兼容任何 ≥8 的 JRE）：
 *   javac --release 8 -d <out> MjhlProbe.java
 * 产物放到 entry/src/main/resources/rawfile/probe/MjhlProbe.class
 */
public class MjhlProbe {

    public static void main(String[] args) {
        out("MJHL-PROBE-BEGIN");
        out("java.version=" + System.getProperty("java.version"));
        out("java.vm.name=" + System.getProperty("java.vm.name"));
        out("java.vm.version=" + System.getProperty("java.vm.version"));
        out("java.vendor=" + System.getProperty("java.vendor"));
        out("os.name=" + System.getProperty("os.name"));
        out("os.arch=" + System.getProperty("os.arch"));
        out("file.encoding=" + System.getProperty("file.encoding"));
        out("java.home=" + System.getProperty("java.home"));
        out("user.dir=" + System.getProperty("user.dir"));

        Runtime rt = Runtime.getRuntime();
        out("heap.free=" + (rt.freeMemory() >> 20) + "MB"
                + " total=" + (rt.totalMemory() >> 20) + "MB"
                + " max=" + (rt.maxMemory() >> 20) + "MB");

        // 跑一段真实计算，证明解释器 / JIT 通路是通的
        long sum = 0L;
        for (int i = 0; i < 2000000; i++) {
            sum += i;
        }
        out("loop.sum=" + sum);

        // 再证明一次字符串与异常机制可用
        StringBuilder sb = new StringBuilder();
        sb.append("thread=").append(Thread.currentThread().getName());
        sb.append(" cores=").append(rt.availableProcessors());
        out(sb.toString());
        try {
            throw new IllegalStateException("expected");
        } catch (IllegalStateException e) {
            out("catch.ok=" + e.getMessage());
        }

        if (args != null && args.length > 0) {
            StringBuilder a = new StringBuilder();
            for (int i = 0; i < args.length; i++) {
                if (i > 0) {
                    a.append(' ');
                }
                a.append(args[i]);
            }
            out("args=" + a.toString());
        }

        out("MJHL-PROBE-OK");
    }

    private static void out(String s) {
        System.out.println(s);
    }
}
