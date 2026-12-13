/**
 * EMCL 原生 Java 运行时宿主。
 *
 * 目的：给 ArkTS 层一个「能不能真的跑起 JVM」的确定答案，而不是靠猜。
 * 提供三类能力：
 *
 * 1. 探测（probe）——目标目录是不是一个结构完整的 JRE，架构对不对
 * 2. 进程内加载（dlopenJvm）—— dlopen libjvm.so + 取 JNI_CreateJavaVM 符号
 * 3. 外部进程（spawnJava）—— fork + execv 直接跑 java 二进制
 *
 * 为什么两条路都留：鸿蒙应用沙箱对 fork/exec 的限制在不同版本上不一致，
 * 而进程内 dlopen 不需要新进程。哪条可用由运行时结果说话，不做假设。
 *
 * 所有函数都返回 JSON 字符串或数字，绝不抛出 C++ 异常穿过 NAPI 边界。
 */

#include "napi/native_api.h"

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <sys/stat.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

// JDK 官方 jni.h + 本工程自带的 jni_md.h（musl/aarch64 适配），见 cpp/jni/
#include "jni/jni.h"

namespace {

constexpr size_t kMaxReadText = 512 * 1024;

std::string JsonEscape(const std::string &in) {
    std::string out;
    out.reserve(in.size() + 16);
    for (char c : in) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (static_cast<unsigned char>(c) < 0x20) {
                    char buf[8];
                    snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned char>(c));
                    out += buf;
                } else {
                    out += c;
                }
        }
    }
    return out;
}

std::string ArgString(napi_env env, napi_value v) {
    size_t len = 0;
    if (napi_get_value_string_utf8(env, v, nullptr, 0, &len) != napi_ok) {
        return std::string();
    }
    std::vector<char> buf(len + 1, '\0');
    size_t copied = 0;
    if (napi_get_value_string_utf8(env, v, buf.data(), len + 1, &copied) != napi_ok) {
        return std::string();
    }
    return std::string(buf.data(), copied);
}

napi_value MakeString(napi_env env, const std::string &s) {
    napi_value out = nullptr;
    napi_create_string_utf8(env, s.c_str(), s.size(), &out);
    return out;
}

bool PathExists(const std::string &path) {
    struct stat st{};
    return stat(path.c_str(), &st) == 0;
}

bool PathIsDir(const std::string &path) {
    struct stat st{};
    if (stat(path.c_str(), &st) != 0) {
        return false;
    }
    return S_ISDIR(st.st_mode);
}

bool ReadWholeFile(const std::string &path, std::string &out, size_t maxBytes) {
    int fd = open(path.c_str(), O_RDONLY);
    if (fd < 0) {
        return false;
    }
    out.clear();
    char buf[8192];
    size_t total = 0;
    while (total < maxBytes) {
        ssize_t n = read(fd, buf, sizeof(buf));
        if (n <= 0) {
            break;
        }
        out.append(buf, static_cast<size_t>(n));
        total += static_cast<size_t>(n);
    }
    close(fd);
    return true;
}

/** 从 release 文件里取 JAVA_VERSION="17.0.2"，取不到返回空 */
std::string ParseReleaseVersion(const std::string &releaseText) {
    const std::string key = "JAVA_VERSION=";
    size_t pos = releaseText.find(key);
    if (pos == std::string::npos) {
        return std::string();
    }
    size_t start = pos + key.size();
    while (start < releaseText.size() &&
           (releaseText[start] == '"' || releaseText[start] == ' ' || releaseText[start] == '\'')) {
        ++start;
    }
    size_t end = start;
    while (end < releaseText.size() && releaseText[end] != '"' && releaseText[end] != '\'' &&
           releaseText[end] != '\n' && releaseText[end] != '\r') {
        ++end;
    }
    if (end <= start) {
        return std::string();
    }
    return releaseText.substr(start, end - start);
}

const char *MachineName(uint16_t machine, int bits) {
    if (machine == 0xB7) {
        return "aarch64";
    }
    if (machine == 0x3E) {
        return "x86_64";
    }
    if (machine == 0x28) {
        return "arm";
    }
    if (machine == 0x03) {
        return "x86";
    }
    if (bits == 1) {
        return "unknown32";
    }
    return "unknown64";
}

struct ElfInfoResult {
    bool ok = false;
    bool isElf = false;
    int bits = 0;
    int machine = 0;
    std::string arch;
    std::string error;
};

ElfInfoResult InspectElf(const std::string &path) {
    ElfInfoResult r;
    unsigned char head[20] = {0};
    int fd = open(path.c_str(), O_RDONLY);
    if (fd < 0) {
        r.error = std::string("无法打开文件（errno=") + std::to_string(errno) + "）";
        return r;
    }
    ssize_t n = read(fd, head, sizeof(head));
    close(fd);
    if (n < 20) {
        r.error = "文件太小，不是可执行文件";
        return r;
    }
    r.ok = true;
    if (!(head[0] == 0x7F && head[1] == 'E' && head[2] == 'L' && head[3] == 'F')) {
        r.isElf = false;
        r.error = "不是 ELF 可执行文件";
        return r;
    }
    r.isElf = true;
    r.bits = (head[4] == 2) ? 64 : 32;
    // e_machine 在小端下位于偏移 18
    r.machine = static_cast<int>(head[18]) | (static_cast<int>(head[19]) << 8);
    r.arch = MachineName(static_cast<uint16_t>(r.machine), head[4]);
    return r;
}

/** 极简 JSON 字符串数组解析，避免为几个参数引入 JSON 库 */
bool ParseStringArray(const std::string &json, std::vector<std::string> &out) {
    size_t i = 0;
    const size_t n = json.size();
    while (i < n && json[i] != '[') {
        ++i;
    }
    if (i >= n) {
        return false;
    }
    ++i;
    while (i < n) {
        while (i < n && (json[i] == ' ' || json[i] == ',' || json[i] == '\n' || json[i] == '\r')) {
            ++i;
        }
        if (i >= n || json[i] == ']') {
            return true;
        }
        if (json[i] != '"') {
            ++i;
            continue;
        }
        ++i;
        std::string cur;
        while (i < n && json[i] != '"') {
            char c = json[i];
            if (c == '\\' && i + 1 < n) {
                char e = json[i + 1];
                if (e == 'n') {
                    cur += '\n';
                } else if (e == 't') {
                    cur += '\t';
                } else if (e == 'r') {
                    cur += '\r';
                } else if (e == '"') {
                    cur += '"';
                } else if (e == '\\') {
                    cur += '\\';
                } else if (e == '/') {
                    cur += '/';
                } else {
                    cur += e;
                }
                i += 2;
                continue;
            }
            cur += c;
            ++i;
        }
        if (i < n && json[i] == '"') {
            ++i;
        }
        out.push_back(cur);
    }
    return true;
}

/** 判断是否 Mach-O（macOS / iOS 构建）：64 位 0xFEEDFACF、32 位 0xFEEDFACE、通用包 0xCAFEBABE */
bool IsMachO(const std::string &path) {
    unsigned char head[4] = {0, 0, 0, 0};
    int fd = open(path.c_str(), O_RDONLY);
    if (fd < 0) {
        return false;
    }
    ssize_t n = read(fd, head, 4);
    close(fd);
    if (n < 4) {
        return false;
    }
    if (head[0] == 0xCF && head[1] == 0xFA && head[2] == 0xED && head[3] == 0xFE) {
        return true;
    }
    if (head[0] == 0xCE && head[1] == 0xFA && head[2] == 0xED && head[3] == 0xFE) {
        return true;
    }
    if (head[0] == 0xCA && head[1] == 0xFE && head[2] == 0xBA && head[3] == 0xBE) {
        return true;
    }
    return false;
}

/** 目录里是否存在 libjvm.dylib（macOS/iOS 特征） */
bool HasDylibJvm(const std::string &dir) {
    const char *candidates[] = {
        "/lib/server/libjvm.dylib",
        "/lib/libjvm.dylib",
        "/jre/lib/server/libjvm.dylib",
    };
    for (const char *rel : candidates) {
        if (PathExists(dir + rel)) {
            return true;
        }
    }
    return false;
}

/** 在 JRE 目录里找 libjvm.so，覆盖 Linux 与 macOS 两种布局习惯 */
std::string FindLibJvm(const std::string &dir) {
    const char *candidates[] = {
        "/lib/server/libjvm.so",
        "/lib/aarch64/server/libjvm.so",
        "/lib/amd64/server/libjvm.so",
        "/jre/lib/server/libjvm.so",
        "/lib/client/libjvm.so",
    };
    for (const char *rel : candidates) {
        std::string p = dir + rel;
        if (PathExists(p)) {
            return p;
        }
    }
    return std::string();
}

}  // namespace

/* ============================================================
 * 进程内 JVM：真正创建虚拟机、跑字节码
 *
 * 与 dlopenJvm（只解析符号）不同，这里会走完 JNI_CreateJavaVM，
 * 因此能给出「这份 JRE 到底能不能在鸿蒙进程里活着」的确定结论。
 *
 * 线程模型：VM 必须由固定线程创建并作为主线程存在，ArkTS 线程不能被它
 * 长期占用（否则界面卡死）。所以 startVm 立即返回，真正的工作在
 * 独立 pthread 里做，UI 通过 pollVm 轮询状态。
 * ============================================================ */

namespace {

constexpr int kVmIdle = 0;
constexpr int kVmCreating = 1;
constexpr int kVmRunning = 2;
constexpr int kVmDone = 3;
constexpr int kVmFailed = 4;

const char *VmStateName(int s) {
    switch (s) {
        case kVmCreating: return "creating";
        case kVmRunning: return "running";
        case kVmDone: return "done";
        case kVmFailed: return "failed";
        default: return "idle";
    }
}

const char *VmErrName(jint rc) {
    switch (rc) {
        case JNI_ERR: return "JNI_ERR";
        case JNI_EDETACHED: return "JNI_EDETACHED";
        case JNI_EVERSION: return "JNI_EVERSION";
        case JNI_ENOMEM: return "JNI_ENOMEM";
        case JNI_EEXIST: return "JNI_EEXIST";
        case JNI_EINVAL: return "JNI_EINVAL";
        default: return "未知错误码";
    }
}

long long NowMs() {
    struct timespec ts{};
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return static_cast<long long>(ts.tv_sec) * 1000 + ts.tv_nsec / 1000000;
}

struct VmSnapshot {
    int state = kVmIdle;
    std::string error;
    std::string version;
    std::string vmName;
    std::string vmVersion;
    std::string osArch;
    bool mainRan = false;
    std::string mainClass;
    std::string mainError;
    std::string output;
    long long costMs = 0;
};

pthread_mutex_t g_vmMutex = PTHREAD_MUTEX_INITIALIZER;
VmSnapshot g_vm;
JavaVM *g_vmHandle = nullptr;
bool g_stopRequested = false;

struct VmJob {
    std::string jreDir;
    std::string logPath;
    std::string mainClass;
    std::vector<std::string> vmArgs;
    std::vector<std::string> mainArgs;
    /** 复用进程里已经存在的 VM，而不是新建 */
    bool reuse = false;
};

void VmPublish(const VmSnapshot &s) {
    pthread_mutex_lock(&g_vmMutex);
    g_vm = s;
    pthread_mutex_unlock(&g_vmMutex);
}

void VmSetState(int state) {
    pthread_mutex_lock(&g_vmMutex);
    g_vm.state = state;
    pthread_mutex_unlock(&g_vmMutex);
}

/** jstring -> std::string，永不抛异常 */
std::string JString(JNIEnv *env, jstring s) {
    if (s == nullptr) {
        return std::string();
    }
    const char *c = env->GetStringUTFChars(s, nullptr);
    if (c == nullptr) {
        return std::string();
    }
    std::string out(c);
    env->ReleaseStringUTFChars(s, c);
    return out;
}

/** System.getProperty(key)，取不到返回空串 */
std::string JProp(JNIEnv *env, const char *key) {
    std::string out;
    if (env->PushLocalFrame(16) != 0) {
        return out;
    }
    jclass sysCls = env->FindClass("java/lang/System");
    if (sysCls != nullptr) {
        jmethodID get = env->GetStaticMethodID(
            sysCls, "getProperty", "(Ljava/lang/String;)Ljava/lang/String;");
        if (get != nullptr) {
            jstring k = env->NewStringUTF(key);
            jstring v = static_cast<jstring>(env->CallStaticObjectMethod(sysCls, get, k));
            if (v != nullptr) {
                out = JString(env, v);
            }
            if (env->ExceptionCheck()) {
                env->ExceptionClear();
            }
        }
    }
    env->PopLocalFrame(nullptr);
    return out;
}

/** 取当前挂起异常的 toString 文本；没有异常返回空串 */
std::string JTakeException(JNIEnv *env) {
    jthrowable t = env->ExceptionOccurred();
    if (t == nullptr) {
        return std::string();
    }
    env->ExceptionClear();
    std::string out;
    if (env->PushLocalFrame(16) != 0) {
        return std::string("（有异常，但无法读取详情）");
    }
    jclass cls = env->GetObjectClass(t);
    if (cls != nullptr) {
        jmethodID toStr = env->GetMethodID(cls, "toString", "()Ljava/lang/String;");
        if (toStr != nullptr) {
            jstring s = static_cast<jstring>(env->CallObjectMethod(t, toStr));
            if (s != nullptr) {
                out = JString(env, s);
            }
        }
    }
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
    }
    env->PopLocalFrame(nullptr);
    return out.empty() ? std::string("（有异常，但无法读取详情）") : out;
}

/**
 * 把 System.out / System.err 重定向到文件。
 * 这样 Java 侧 println 的内容能被读回来展示，而不只是进系统日志。
 */
bool JRedirectStdIo(JNIEnv *env, const std::string &path) {
    jclass fosCls = env->FindClass("java/io/FileOutputStream");
    if (fosCls == nullptr) {
        env->ExceptionClear();
        return false;
    }
    jmethodID fosCtor = env->GetMethodID(fosCls, "<init>", "(Ljava/lang/String;)V");
    if (fosCtor == nullptr) {
        env->ExceptionClear();
        return false;
    }
    jstring p = env->NewStringUTF(path.c_str());
    jobject fos = env->NewObject(fosCls, fosCtor, p);
    if (fos == nullptr) {
        env->ExceptionClear();
        return false;
    }
    jclass psCls = env->FindClass("java/io/PrintStream");
    if (psCls == nullptr) {
        env->ExceptionClear();
        return false;
    }
    jmethodID psCtor = env->GetMethodID(psCls, "<init>", "(Ljava/io/OutputStream;)V");
    if (psCtor == nullptr) {
        env->ExceptionClear();
        return false;
    }
    jobject ps = env->NewObject(psCls, psCtor, fos);
    if (ps == nullptr) {
        env->ExceptionClear();
        return false;
    }
    jclass sysCls = env->FindClass("java/lang/System");
    if (sysCls == nullptr) {
        env->ExceptionClear();
        return false;
    }
    jmethodID setOut = env->GetStaticMethodID(sysCls, "setOut", "(Ljava/io/PrintStream;)V");
    jmethodID setErr = env->GetStaticMethodID(sysCls, "setErr", "(Ljava/io/PrintStream;)V");
    if (setOut == nullptr || setErr == nullptr) {
        env->ExceptionClear();
        return false;
    }
    env->CallStaticVoidMethod(sysCls, setOut, ps);
    env->CallStaticVoidMethod(sysCls, setErr, ps);
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
        return false;
    }
    // 同步文件的 PrintStream 需要显式 flush，最后 close 才会真正落盘
    jmethodID flush = env->GetMethodID(psCls, "flush", "()V");
    jmethodID close = env->GetMethodID(psCls, "close", "()V");
    if (flush != nullptr && close != nullptr) {
        // 由 JFlushAndCloseStdIo 在跑完后调用
    }
    return true;
}

/** 收尾：flush 并关闭当前 System.out（PrintStream.close 会带着 FileOutputStream 一起关） */
void JFlushAndCloseStdIo(JNIEnv *env) {
    jclass sysCls = env->FindClass("java/lang/System");
    if (sysCls == nullptr) {
        env->ExceptionClear();
        return;
    }
    jfieldID outF = env->GetStaticFieldID(sysCls, "out", "Ljava/io/PrintStream;");
    if (outF == nullptr) {
        env->ExceptionClear();
        return;
    }
    jobject out = env->GetStaticObjectField(sysCls, outF);
    if (out == nullptr) {
        return;
    }
    jclass psCls = env->FindClass("java/io/PrintStream");
    if (psCls == nullptr) {
        env->ExceptionClear();
        return;
    }
    jmethodID close = env->GetMethodID(psCls, "close", "()V");
    if (close != nullptr) {
        env->CallVoidMethod(out, close);
    }
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
    }
}

/** 调用 mainClass.main(String[])；成功返回 true */
bool JRunMain(JNIEnv *env, const std::string &mainClass,
              const std::vector<std::string> &args, std::string &err) {
    std::string slash = mainClass;
    for (size_t i = 0; i < slash.size(); ++i) {
        if (slash[i] == '.') {
            slash[i] = '/';
        }
    }
    jclass cls = env->FindClass(slash.c_str());
    if (cls == nullptr) {
        err = JTakeException(env);
        if (err.empty()) {
            err = "找不到主类 " + mainClass + "（检查 classpath 与类名）";
        }
        return false;
    }
    jmethodID main = env->GetStaticMethodID(cls, "main", "([Ljava/lang/String;)V");
    if (main == nullptr) {
        err = JTakeException(env);
        if (err.empty()) {
            err = "主类 " + mainClass + " 没有 public static void main(String[])";
        }
        return false;
    }
    jclass strCls = env->FindClass("java/lang/String");
    jobjectArray arr = env->NewObjectArray(static_cast<jsize>(args.size()), strCls, nullptr);
    for (size_t i = 0; i < args.size(); ++i) {
        jstring s = env->NewStringUTF(args[i].c_str());
        env->SetObjectArrayElement(arr, static_cast<jsize>(i), s);
    }
    env->CallStaticVoidMethod(cls, main, arr);
    std::string ex = JTakeException(env);
    if (!ex.empty()) {
        err = ex;
        return false;
    }
    return true;
}

/** 复用已有 VM：把当前线程挂上去 -> 跑主类 -> 脱离（不销毁 VM） */
void RunInExistingVm(VmJob *job, VmSnapshot &snap, long long t0) {
    JavaVM *vm = g_vmHandle;
    if (vm == nullptr) {
        snap.state = kVmFailed;
        snap.error = "没有可复用的 JVM";
        snap.costMs = NowMs() - t0;
        VmPublish(snap);
        return;
    }
    JNIEnv *env = nullptr;
    const jint arc = vm->AttachCurrentThread(reinterpret_cast<void **>(&env), nullptr);
    if (arc != JNI_OK || env == nullptr) {
        snap.state = kVmFailed;
        snap.error = std::string("附加到已有 JVM 失败（") + VmErrName(arc) + "）";
        snap.costMs = NowMs() - t0;
        VmPublish(snap);
        return;
    }
    VmSetState(kVmRunning);
    snap.version = JProp(env, "java.version");
    snap.vmName = JProp(env, "java.vm.name");
    snap.vmVersion = JProp(env, "java.vm.version");
    snap.osArch = JProp(env, "os.arch");

    if (!job->mainClass.empty()) {
        if (!job->logPath.empty()) {
            JRedirectStdIo(env, job->logPath);
        }
        std::string err;
        const bool ok = JRunMain(env, job->mainClass, job->mainArgs, err);
        if (!job->logPath.empty()) {
            JFlushAndCloseStdIo(env);
            std::string text;
            if (ReadWholeFile(job->logPath, text, kMaxReadText)) {
                snap.output = text;
            }
        }
        snap.mainRan = ok;
        snap.mainError = err;
    }
    snap.state = kVmDone;
    snap.costMs = NowMs() - t0;
    VmPublish(snap);
    vm->DetachCurrentThread();
}

/** VM 线程：创建 VM -> 读属性 -> 跑主类 -> 发布结果 */
void *VmThreadMain(void *raw) {
    VmJob *job = static_cast<VmJob *>(raw);
    VmSnapshot snap;
    snap.mainClass = job->mainClass;
    const long long t0 = NowMs();

    if (job->reuse) {
        RunInExistingVm(job, snap, t0);
        delete job;
        return nullptr;
    }

    std::string lib = FindLibJvm(job->jreDir);
    if (lib.empty()) {
        snap.state = kVmFailed;
        snap.error = "JRE 目录里没有 libjvm.so，无法创建 JVM";
        snap.costMs = NowMs() - t0;
        VmPublish(snap);
        delete job;
        return nullptr;
    }

    dlerror();
    void *handle = dlopen(lib.c_str(), RTLD_NOW | RTLD_GLOBAL);
    if (handle == nullptr) {
        const char *e = dlerror();
        snap.state = kVmFailed;
        snap.error = std::string("dlopen libjvm.so 失败：") + (e != nullptr ? e : "未知错误");
        snap.costMs = NowMs() - t0;
        VmPublish(snap);
        delete job;
        return nullptr;
    }

    typedef jint (*CreateJavaVmFn)(JavaVM **, void **, void *);
    CreateJavaVmFn create = reinterpret_cast<CreateJavaVmFn>(dlsym(handle, "JNI_CreateJavaVM"));
    if (create == nullptr) {
        snap.state = kVmFailed;
        snap.error = "libjvm.so 里没有 JNI_CreateJavaVM 符号";
        snap.costMs = NowMs() - t0;
        VmPublish(snap);
        delete job;
        return nullptr;
    }

    std::vector<std::string> opts = job->vmArgs;
    std::vector<JavaVMOption> vopts(opts.size());
    for (size_t i = 0; i < opts.size(); ++i) {
        vopts[i].optionString = const_cast<char *>(opts[i].c_str());
        vopts[i].extraInfo = nullptr;
    }
    JavaVMInitArgs args;
    memset(&args, 0, sizeof(args));
    args.version = JNI_VERSION_1_8;
    args.nOptions = static_cast<jint>(vopts.size());
    args.options = vopts.empty() ? nullptr : vopts.data();
    // 严格模式：不认识的参数直接失败，好让用户看到是哪一条写错了
    args.ignoreUnrecognized = JNI_FALSE;

    VmSetState(kVmCreating);
    JNIEnv *env = nullptr;
    JavaVM *vm = nullptr;
    jint rc = create(&vm, reinterpret_cast<void **>(&env), &args);
    if (rc != JNI_OK || vm == nullptr || env == nullptr) {
        char buf[200];
        snprintf(buf, sizeof(buf), "JNI_CreateJavaVM 返回 %d（%s）", static_cast<int>(rc), VmErrName(rc));
        snap.state = kVmFailed;
        snap.error = std::string(buf) +
            "；常见原因：libjvm 依赖的动态库缺失、musl 版本不匹配、某个 JVM 参数不被接受。";
        snap.costMs = NowMs() - t0;
        VmPublish(snap);
        delete job;
        return nullptr;
    }
    g_vmHandle = vm;
    VmSetState(kVmRunning);

    snap.version = JProp(env, "java.version");
    snap.vmName = JProp(env, "java.vm.name");
    snap.vmVersion = JProp(env, "java.vm.version");
    snap.osArch = JProp(env, "os.arch");

    if (!job->mainClass.empty()) {
        if (!job->logPath.empty()) {
            JRedirectStdIo(env, job->logPath);
        }
        std::string err;
        const bool ok = JRunMain(env, job->mainClass, job->mainArgs, err);
        if (!job->logPath.empty()) {
            JFlushAndCloseStdIo(env);
            std::string text;
            if (ReadWholeFile(job->logPath, text, kMaxReadText)) {
                snap.output = text;
            }
        }
        snap.mainRan = ok;
        snap.mainError = err;
    }

    // VM 已经跑起来过就算 done；主类失败单独记在 mainRan/mainError 里，
    // 这样「VM 起不来」和「VM 起来了但类有问题」能区分开
    snap.state = kVmDone;
    snap.costMs = NowMs() - t0;
    VmPublish(snap);

    // 故意不调用 DestroyJavaVM：HotSpot 在同一个进程里被销毁后不支持再次创建，
    // 而「再点一次自检」是用户的正常操作。保留 VM，下次走复用分支（见 RunInExistingVm）。
    g_vmHandle = vm;
    delete job;
    return nullptr;
}

/** 停止请求的清理线程：DestroyJavaVM 可能阻塞，不能占着 ArkTS 线程 */
void *VmStopThread(void *raw) {
    JavaVM *vm = static_cast<JavaVM *>(raw);
    vm->DestroyJavaVM();
    g_vmHandle = nullptr;
    VmSetState(kVmIdle);
    return nullptr;
}

}  // namespace

/* ---------------- NAPI 导出 ---------------- */

/** elfInfo(path) -> { ok, isElf, bits, machine, arch, error } */
static napi_value ElfInfo(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string path;
    if (argc >= 1) {
        path = ArgString(env, args[0]);
    }
    ElfInfoResult r = InspectElf(path);
    std::string json = "{";
    json += "\"ok\":" + std::string(r.ok ? "true" : "false");
    json += ",\"isElf\":" + std::string(r.isElf ? "true" : "false");
    json += ",\"bits\":" + std::to_string(r.bits);
    json += ",\"machine\":" + std::to_string(r.machine);
    json += ",\"arch\":\"" + JsonEscape(r.arch) + "\"";
    json += ",\"error\":\"" + JsonEscape(r.error) + "\"";
    json += "}";
    return MakeString(env, json);
}

/**
 * probe(jreDir) -> { found, javaBin, jvmLib, version, arch, launcherArch, error }
 * 只做静态检查，不加载、不执行，因此可以随便调。
 */
static napi_value Probe(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string dir;
    if (argc >= 1) {
        dir = ArgString(env, args[0]);
    }

    bool found = false;
    std::string javaBin;
    std::string jvmLib;
    std::string version;
    std::string arch;
    std::string launcherArch;
    std::string error;

    if (dir.empty()) {
        error = "未指定 JRE 目录";
    } else if (!PathExists(dir)) {
        error = "JRE 目录不存在";
    } else if (!PathIsDir(dir)) {
        error = "给定路径不是目录";
    } else {
        javaBin = dir + "/bin/java";
        if (!PathExists(javaBin)) {
            error = "缺少 bin/java，目录结构不像标准 JRE";
        } else {
            ElfInfoResult ei = InspectElf(javaBin);
            if (ei.ok && ei.isElf) {
                arch = ei.arch;
            }
            // 本进程自身架构，用于对比，判断这份 JRE 能不能被加载
            ElfInfoResult self = InspectElf("/proc/self/exe");
            if (self.ok && self.isElf) {
                launcherArch = self.arch;
            }
            jvmLib = FindLibJvm(dir);
            std::string releaseText;
            if (ReadWholeFile(dir + "/release", releaseText, 64 * 1024)) {
                version = ParseReleaseVersion(releaseText);
            }
            if (!jvmLib.empty()) {
                found = true;
            } else if (HasDylibJvm(dir)) {
                // 常见的坑：asset 名带 arm64 但其实是 macOS/iOS 构建
                error = "检测到 macOS/iOS 构建（libjvm.dylib），HarmonyOS 需要 .so 的 ELF 构建";
            } else if (IsMachO(javaBin)) {
                error = "bin/java 是 Mach-O 可执行文件（macOS/iOS），不是 ELF，无法在本机加载";
            } else {
                error = "缺少 libjvm.so，这是一份 JRE 但不是可嵌入的完整运行时";
            }
            if (!arch.empty() && !launcherArch.empty() && arch != launcherArch) {
                found = false;
                error = "架构不匹配：JRE 是 " + arch + "，本机是 " + launcherArch;
            }
        }
    }

    std::string json = "{";
    json += "\"found\":" + std::string(found ? "true" : "false");
    json += ",\"javaBin\":\"" + JsonEscape(javaBin) + "\"";
    json += ",\"jvmLib\":\"" + JsonEscape(jvmLib) + "\"";
    json += ",\"version\":\"" + JsonEscape(version) + "\"";
    json += ",\"arch\":\"" + JsonEscape(arch) + "\"";
    json += ",\"launcherArch\":\"" + JsonEscape(launcherArch) + "\"";
    json += ",\"error\":\"" + JsonEscape(error) + "\"";
    json += "}";
    return MakeString(env, json);
}

/**
 * dlopenJvm(jreDir) -> { ok, symbol, error }
 * 真的把 libjvm.so 加载进进程并解析 JNI_CreateJavaVM。
 * 解析成功即说明「进程内起 JVM」这条路在该设备上可行。
 */
static napi_value DlopenJvm(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string dir;
    if (argc >= 1) {
        dir = ArgString(env, args[0]);
    }

    bool ok = false;
    std::string symbol;
    std::string error;
    std::string lib = FindLibJvm(dir);
    if (lib.empty()) {
        error = "未找到 libjvm.so";
    } else {
        dlerror();
        void *handle = dlopen(lib.c_str(), RTLD_NOW | RTLD_GLOBAL);
        if (handle == nullptr) {
            const char *e = dlerror();
            error = e != nullptr ? std::string(e) : "dlopen 失败（无错误信息）";
        } else {
            dlerror();
            void *sym = dlsym(handle, "JNI_CreateJavaVM");
            if (sym == nullptr) {
                const char *e = dlerror();
                error = e != nullptr ? std::string(e) : "未找到 JNI_CreateJavaVM 符号";
            } else {
                ok = true;
                symbol = "JNI_CreateJavaVM";
            }
            // 只做探测，不创建 VM，随后卸载
            dlclose(handle);
        }
    }

    std::string json = "{";
    json += "\"ok\":" + std::string(ok ? "true" : "false");
    json += ",\"libjvm\":\"" + JsonEscape(lib) + "\"";
    json += ",\"symbol\":\"" + JsonEscape(symbol) + "\"";
    json += ",\"error\":\"" + JsonEscape(error) + "\"";
    json += "}";
    return MakeString(env, json);
}

/**
 * spawnJava(javaBin, argsJson, workDir, logPath) -> pid（正数）
 * 失败返回 -errno，便于上层区分「沙箱禁止 fork」与「参数错误」。
 */
static napi_value SpawnJava(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    std::string javaBin;
    std::string argsJson = "[]";
    std::string workDir;
    std::string logPath;
    if (argc >= 1) {
        javaBin = ArgString(env, args[0]);
    }
    if (argc >= 2) {
        argsJson = ArgString(env, args[1]);
    }
    if (argc >= 3) {
        workDir = ArgString(env, args[2]);
    }
    if (argc >= 4) {
        logPath = ArgString(env, args[3]);
    }

    napi_value out = nullptr;
    if (javaBin.empty() || !PathExists(javaBin)) {
        napi_create_int32(env, -ENOENT, &out);
        return out;
    }

    std::vector<std::string> extra;
    ParseStringArray(argsJson, extra);

    pid_t pid = fork();
    if (pid < 0) {
        napi_create_int32(env, -errno, &out);
        return out;
    }

    if (pid == 0) {
        // 子进程：切工作目录、把 stdout/stderr 重定向到日志
        if (!workDir.empty()) {
            if (chdir(workDir.c_str()) != 0) {
                _exit(126);
            }
        }
        if (!logPath.empty()) {
            int fd = open(logPath.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
            if (fd >= 0) {
                dup2(fd, STDOUT_FILENO);
                dup2(fd, STDERR_FILENO);
                close(fd);
            }
        }
        std::vector<char *> argv;
        argv.push_back(const_cast<char *>(javaBin.c_str()));
        for (auto &a : extra) {
            argv.push_back(const_cast<char *>(a.c_str()));
        }
        argv.push_back(nullptr);
        execv(javaBin.c_str(), argv.data());
        _exit(127);
    }

    napi_create_int32(env, static_cast<int32_t>(pid), &out);
    return out;
}

/** isAlive(pid) -> bool */
static napi_value IsAlive(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t pid = 0;
    if (argc >= 1) {
        napi_get_value_int32(env, args[0], &pid);
    }
    bool alive = false;
    if (pid > 0) {
        alive = (kill(static_cast<pid_t>(pid), 0) == 0) || (errno == EPERM);
    }
    napi_value out = nullptr;
    napi_get_boolean(env, alive, &out);
    return out;
}

/** kill(pid) -> bool */
static napi_value KillProcess(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t pid = 0;
    if (argc >= 1) {
        napi_get_value_int32(env, args[0], &pid);
    }
    bool ok = false;
    if (pid > 0) {
        ok = (kill(static_cast<pid_t>(pid), SIGTERM) == 0);
    }
    napi_value out = nullptr;
    napi_get_boolean(env, ok, &out);
    return out;
}

/** readTail(path, maxBytes) -> 文本尾部；读不到返回空串 */
static napi_value ReadTail(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string path;
    int32_t maxBytes = 8192;
    if (argc >= 1) {
        path = ArgString(env, args[0]);
    }
    if (argc >= 2) {
        napi_get_value_int32(env, args[1], &maxBytes);
    }
    std::string text;
    if (path.empty() || !ReadWholeFile(path, text, static_cast<size_t>(kMaxReadText))) {
        return MakeString(env, std::string());
    }
    if (maxBytes > 0 && text.size() > static_cast<size_t>(maxBytes)) {
        text = text.substr(text.size() - static_cast<size_t>(maxBytes));
    }
    return MakeString(env, text);
}

/** sysInfo() -> { ok, arch, kernel, totalMemMb, pageSize, cores } */
static napi_value SysInfo(napi_env env, napi_callback_info info) {
    (void)info;
    struct utsname u{};
    std::string arch;
    std::string kernel;
    if (uname(&u) == 0) {
        arch = u.machine;
        kernel = u.release;
    }
    long totalKb = 0;
    std::string mem;
    if (ReadWholeFile("/proc/meminfo", mem, 16 * 1024)) {
        size_t p = mem.find("MemTotal:");
        if (p != std::string::npos) {
            totalKb = strtol(mem.c_str() + p + 9, nullptr, 10);
        }
    }
    long pageSize = sysconf(_SC_PAGESIZE);
    long cores = sysconf(_SC_NPROCESSORS_ONLN);

    std::string json = "{";
    json += "\"ok\":true";
    json += ",\"arch\":\"" + JsonEscape(arch) + "\"";
    json += ",\"kernel\":\"" + JsonEscape(kernel) + "\"";
    json += ",\"totalMemMb\":" + std::to_string(totalKb / 1024);
    json += ",\"pageSize\":" + std::to_string(pageSize > 0 ? pageSize : 0);
    json += ",\"cores\":" + std::to_string(cores > 0 ? cores : 0);
    json += "}";
    return MakeString(env, json);
}

/**
 * startVm(jreDir, vmArgsJson, mainClass, mainArgsJson, logPath) -> { ok, message }
 * 立即返回，真正的创建在独立线程里做；结果用 pollVm 取。
 */
static napi_value StartVm(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    std::string jreDir;
    std::string vmArgsJson = "[]";
    std::string mainClass;
    std::string mainArgsJson = "[]";
    std::string logPath;
    if (argc >= 1) {
        jreDir = ArgString(env, args[0]);
    }
    if (argc >= 2) {
        vmArgsJson = ArgString(env, args[1]);
    }
    if (argc >= 3) {
        mainClass = ArgString(env, args[2]);
    }
    if (argc >= 4) {
        mainArgsJson = ArgString(env, args[3]);
    }
    if (argc >= 5) {
        logPath = ArgString(env, args[4]);
    }

    std::string json;
    if (jreDir.empty()) {
        json = "{\"ok\":false,\"message\":\"未指定 JRE 目录\"}";
        return MakeString(env, json);
    }
    if (!PathIsDir(jreDir)) {
        json = "{\"ok\":false,\"message\":\"JRE 目录不存在或无权限访问\"}";
        return MakeString(env, json);
    }

    pthread_mutex_lock(&g_vmMutex);
    const int state = g_vm.state;
    const bool reuse = state == kVmDone && g_vmHandle != nullptr;
    pthread_mutex_unlock(&g_vmMutex);
    if (state == kVmCreating || state == kVmRunning) {
        json = "{\"ok\":false,\"message\":\"已有 JVM 正在创建或运行，请先停止\"}";
        return MakeString(env, json);
    }

    VmJob *job = new VmJob();
    job->reuse = reuse;
    job->jreDir = jreDir;
    job->mainClass = mainClass;
    job->logPath = logPath;
    ParseStringArray(vmArgsJson, job->vmArgs);
    ParseStringArray(mainArgsJson, job->mainArgs);

    VmSnapshot reset;
    reset.state = kVmCreating;
    reset.mainClass = mainClass;
    VmPublish(reset);

    pthread_t tid;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    const int rc = pthread_create(&tid, &attr, VmThreadMain, job);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
        delete job;
        VmSnapshot fail;
        fail.state = kVmFailed;
        fail.error = std::string("创建 JVM 线程失败（rc=") + std::to_string(rc) + "）";
        VmPublish(fail);
        json = "{\"ok\":false,\"message\":\"" + JsonEscape(fail.error) + "\"}";
        return MakeString(env, json);
    }

    json = std::string("{\"ok\":true,\"message\":\"") +
        (reuse ? "复用已创建的 JVM，正在执行" : "正在创建 JVM…") + "\"}";
    return MakeString(env, json);
}

/** pollVm() -> { state, error, version, vmName, vmVersion, osArch, mainRan, mainClass, mainError, output, costMs } */
static napi_value PollVm(napi_env env, napi_callback_info info) {
    (void)info;
    VmSnapshot s;
    pthread_mutex_lock(&g_vmMutex);
    s = g_vm;
    s.state = g_vm.state;
    pthread_mutex_unlock(&g_vmMutex);

    std::string json = "{";
    json += "\"state\":\"" + std::string(VmStateName(s.state)) + "\"";
    json += ",\"error\":\"" + JsonEscape(s.error) + "\"";
    json += ",\"version\":\"" + JsonEscape(s.version) + "\"";
    json += ",\"vmName\":\"" + JsonEscape(s.vmName) + "\"";
    json += ",\"vmVersion\":\"" + JsonEscape(s.vmVersion) + "\"";
    json += ",\"osArch\":\"" + JsonEscape(s.osArch) + "\"";
    json += ",\"mainRan\":" + std::string(s.mainRan ? "true" : "false");
    json += ",\"mainClass\":\"" + JsonEscape(s.mainClass) + "\"";
    json += ",\"mainError\":\"" + JsonEscape(s.mainError) + "\"";
    json += ",\"output\":\"" + JsonEscape(s.output) + "\"";
    json += ",\"costMs\":" + std::to_string(s.costMs);
    json += "}";
    return MakeString(env, json);
}

/** stopVm() -> bool：尽最大努力销毁（在独立线程里调 DestroyJavaVM） */
static napi_value StopVm(napi_env env, napi_callback_info info) {
    (void)info;
    JavaVM *vm = g_vmHandle;
    bool ok = false;
    if (vm != nullptr) {
        pthread_t tid;
        pthread_attr_t attr;
        pthread_attr_init(&attr);
        pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
        ok = pthread_create(&tid, &attr, VmStopThread, vm) == 0;
        pthread_attr_destroy(&attr);
    }
    napi_value out = nullptr;
    napi_get_boolean(env, ok, &out);
    return out;
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"elfInfo", nullptr, ElfInfo, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"probe", nullptr, Probe, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"dlopenJvm", nullptr, DlopenJvm, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"spawnJava", nullptr, SpawnJava, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isAlive", nullptr, IsAlive, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"killProcess", nullptr, KillProcess, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"readTail", nullptr, ReadTail, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sysInfo", nullptr, SysInfo, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"startVm", nullptr, StartVm, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"pollVm", nullptr, PollVm, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stopVm", nullptr, StopVm, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module jvruntimeModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "jvruntime",
    .nm_priv = ((void *)0),
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterJvruntimeModule(void) {
    napi_module_register(&jvruntimeModule);
}
