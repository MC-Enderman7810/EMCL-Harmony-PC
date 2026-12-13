/**
 * 原生 Java 运行时宿主（libjvruntime.so）的类型声明。
 * 所有探测类函数返回 JSON 字符串，避免为几个字段引入复杂类型映射。
 */

/** { ok, isElf, bits, machine, arch, error } */
export const elfInfo: (path: string) => string;

/**
 * { found, javaBin, jvmLib, version, arch, launcherArch, error }
 * 只做静态检查，不加载不执行
 */
export const probe: (jreDir: string) => string;

/** { ok, libjvm, symbol, error } —— 进程内 dlopen libjvm.so 并解析 JNI_CreateJavaVM */
export const dlopenJvm: (jreDir: string) => string;

/**
 * fork + execv 启动 java；成功返回 pid（>0），失败返回 -errno
 * argsJson 为字符串数组的 JSON，如 ["-version"]
 */
export const spawnJava: (javaBin: string, argsJson: string, workDir: string, logPath: string) => number;

/** 进程是否存活 */
export const isAlive: (pid: number) => boolean;

/** 发送 SIGTERM */
export const killProcess: (pid: number) => boolean;

/** 读取日志文件尾部 */
export const readTail: (path: string, maxBytes: number) => string;

/** { ok, arch, kernel, totalMemMb, pageSize, cores } —— 设备物理内存等信息 */
export const sysInfo: () => string;

/**
 * 真正创建 JVM（走 JNI_CreateJavaVM），立即返回，结果用 pollVm 取。
 * { ok, message }
 * vmArgsJson 形如 ["-Xmx2048m","-XX:+UseG1GC"]，mainClass 为空表示只创建不跑类
 */
export const startVm: (jreDir: string, vmArgsJson: string, mainClass: string,
  mainArgsJson: string, logPath: string) => string;

/**
 * { state: 'idle'|'creating'|'running'|'done'|'failed', error, version,
 *   vmName, vmVersion, osArch, mainRan, mainClass, mainError, output, costMs }
 */
export const pollVm: () => string;

/** 尽最大努力销毁当前 JVM */
export const stopVm: () => boolean;
