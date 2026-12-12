// SPDX-License-Identifier: Apache-2.0
//
// libonyx_hidl_shim: two libhidl functions that Android 10 added and the
// stock Fire OS 7 vendor's VNDK 28 libhidlbase/libhidltransport lack, and the
// libutils function that the Android 13 sp<> header calls.
//
// The stock vendor wpa_supplicant needs android.hardware.wifi.supplicant@1.2,
// which AOSP's VNDK v28 snapshot does not have. The VNDK v29 snapshot's copy
// (AOSP, Android 10) loads against the v28 libraries except for these two
// symbols. tools/make-onyx-supplicant-prebuilt.sh adds this library to that
// copy's DT_NEEDED.
//
// Both functions do what the Android 9 generated code and libhidl headers did
// (system/libhidl at android-9.0.0_r1: registerAsService in hidl-gen output,
// toBinder in transport/include/hidl/HidlBinderSupport.h), using only symbols
// that the VNDK 28 libhidltransport exports. The Android 13 headers declare
// gBnMap and gBnConstructorMap with other types, so the Android 9 objects are
// named here through asm labels.

#include <string>

#include <android/hidl/base/1.0/BpHwBase.h>
#include <android/hidl/base/1.0/IBase.h>
#include <android/hidl/manager/1.0/IServiceManager.h>
#include <hidl/ConcurrentMap.h>
#include <hwbinder/IBinder.h>
#include <log/log.h>
#include <utils/Errors.h>

using ::android::sp;
using ::android::status_t;
using ::android::wp;
using ::android::hardware::BHwBinder;
using ::android::hardware::BpHwRefBase;
using ::android::hardware::ConcurrentMap;
using ::android::hardware::IBinder;
using ::android::hidl::base::V1_0::BpHwBase;
using ::android::hidl::base::V1_0::IBase;

namespace {

// Android 9 types (transport/include/hidl/Static.h at android-9.0.0_r1).
using BnMapV28 = ConcurrentMap<const IBase*, wp<BHwBinder>>;
using BnConstructorMapV28 = ConcurrentMap<std::string, std::function<sp<IBinder>(void*)>>;

}  // namespace

// android::hardware::details::gBnMap and gBnConstructorMap (objects, not
// pointers, in the VNDK 28 libhidltransport).
extern BnMapV28 v28_gBnMap __asm__("_ZN7android8hardware7details6gBnMapE");
extern BnConstructorMapV28 v28_gBnConstructorMap
        __asm__("_ZN7android8hardware7details17gBnConstructorMapE");
// android::hardware::details::getBnConstructorMap()
BnConstructorMapV28& v28_getBnConstructorMap()
        __asm__("_ZN7android8hardware7details19getBnConstructorMapEv");
// android::hardware::details::getDescriptor(IBase*)
std::string v28_getDescriptor(IBase* iface)
        __asm__("_ZN7android8hardware7details13getDescriptorEPNS_4hidl4base4V1_05IBaseE");
// android::hardware::details::onRegistration(package, interface, instance)
void v28_onRegistration(const std::string& packageName, const std::string& interfaceName,
                        const std::string& instanceName)
        __asm__("_ZN7android8hardware7details14onRegistrationERKNSt3__112basic_stringIcNS2_11char_traitsIcEENS2_9allocatorIcEEEESA_SA_");
// android::hardware::defaultServiceManager()
sp<::android::hidl::manager::V1_0::IServiceManager> v28_defaultServiceManager()
        __asm__("_ZN7android8hardware21defaultServiceManagerEv");

namespace android {

// The Android 13 sp<> (utils/StrongPointer.h) calls this when it is given an
// object on the stack. The VNDK 28 libutils does not have it.
void sp_report_stack_pointer() {
    LOG_ALWAYS_FATAL("sp<> constructed from a pointer to a stack object");
}

namespace hardware {

sp<IBinder> getOrCreateCachedBinder(IBase* ifacePtr) {
    if (ifacePtr == nullptr) {
        return nullptr;
    }
    if (ifacePtr->isRemote()) {
        // Every BpHw* class has the layout of BpHwBase.
        BpHwBase* bpBase = static_cast<BpHwBase*>(ifacePtr);
        return sp<IBinder>(static_cast<BpHwRefBase*>(bpBase)->remote());
    }
    std::string descriptor = v28_getDescriptor(ifacePtr);
    if (descriptor.empty()) {
        return nullptr;
    }
    std::unique_lock<std::mutex> lock = v28_gBnMap.lock();
    wp<BHwBinder> wBnObj = v28_gBnMap.getLocked(ifacePtr, nullptr);
    sp<IBinder> sBnObj = wBnObj.promote();
    if (sBnObj == nullptr) {
        auto func = v28_getBnConstructorMap().get(descriptor, nullptr);
        if (!func) {
            func = v28_gBnConstructorMap.get(descriptor, nullptr);
            if (!func) {
                return nullptr;
            }
        }
        sBnObj = sp<IBinder>(func(static_cast<void*>(ifacePtr)));
        if (sBnObj != nullptr) {
            v28_gBnMap.setLocked(ifacePtr, static_cast<BHwBinder*>(sBnObj.get()));
        }
    }
    return sBnObj;
}

namespace details {

status_t registerAsServiceInternal(const sp<IBase>& service, const std::string& name) {
    if (service == nullptr) {
        return ::android::UNEXPECTED_NULL;
    }
    // "android.hardware.wifi.supplicant@1.2::ISupplicant"
    const std::string descriptor = v28_getDescriptor(service.get());
    const size_t sep = descriptor.find("::");
    if (sep == std::string::npos) {
        return ::android::BAD_VALUE;
    }
    v28_onRegistration(descriptor.substr(0, sep), descriptor.substr(sep + 2), name);

    sp<::android::hidl::manager::V1_0::IServiceManager> sm = v28_defaultServiceManager();
    if (sm == nullptr) {
        return ::android::INVALID_OPERATION;
    }
    bool added = false;
    auto ret = sm->add(name.c_str(), service);
    if (ret.isOk()) {
        added = ret.withDefault(false);
    }
    return added ? ::android::OK : ::android::UNKNOWN_ERROR;
}

}  // namespace details
}  // namespace hardware
}  // namespace android
