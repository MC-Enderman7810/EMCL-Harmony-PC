/*
 * jni_md.h —— jni.h 的 HarmonyOS（musl / aarch64）平台适配。
 *
 * 为什么不用 JDK 自带的 win32/linux 版本：
 *   win32 版把 JNICALL 定义成 __stdcall（ARM64 上无意义，且与 libjvm 实际符号不一致）；
 *   linux 版虽然基本正确，但它依赖 glibc 的 __attribute__ 习惯，且把 jlong 写成 long。
 * 这里按 ABI 事实写死：JNICALL 为空（aarch64 AAPCS 没有调用约定修饰），
 * 64 位机上 long 就是 8 字节，与 libjvm.so 里的 jlong 完全一致。
 *
 * 只覆盖 jni.h 需要的部分，不做多余声明。
 */

#ifndef _JAVASOFT_JNI_MD_H_
#define _JAVASOFT_JNI_MD_H_

#ifndef JNIEXPORT
#define JNIEXPORT __attribute__((visibility("default")))
#endif

#ifndef JNIIMPORT
#define JNIIMPORT
#endif

#ifndef JNICALL
#define JNICALL
#endif

/* int 恒为 32 位 */
typedef int jint;

/* aarch64 / x86_64 都是 LP64，long 为 8 字节，与 HotSpot 的 jlong 一致 */
#ifdef __LP64__
typedef long jlong;
#else
typedef long long jlong;
#endif

typedef signed char jbyte;

#endif /* !_JAVASOFT_JNI_MD_H_ */
