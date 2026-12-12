// SPDX-License-Identifier: Apache-2.0
//
// The Android 17 libc++ headers that libonyx_hidl_shim is built with call
// std::__1::__libcpp_verbose_abort on failed hardening checks. At run time the
// stock vendor wpa_supplicant gets libc++.so from com.android.vndk.v28, which
// predates that function, so without this definition the linker refuses to
// load the shim ("cannot locate symbol", found by comparing the shim's
// imports with prebuilts/vndk/v28 for test 343).
//
// Named through an asm label so that no libc++ header declaration clashes.

#include <stdarg.h>
#include <stdlib.h>

#include <android/log.h>

extern "C" [[noreturn]] void onyx_libcpp_verbose_abort(const char* format, ...)
        __asm__("_ZNSt3__122__libcpp_verbose_abortEPKcz");

extern "C" void onyx_libcpp_verbose_abort(const char* format, ...) {
    va_list ap;
    va_start(ap, format);
    __android_log_vprint(ANDROID_LOG_FATAL, "libc++", format, ap);
    va_end(ap);
    abort();
}
