/*
 * SPDX-License-Identifier: Apache-2.0
 *
 * onyx (LineageOS 24): the legacy camera provider (HIDL provider@2.4,
 * LegacyCameraProviderImpl_2_4) for libcamera's camera HAL on 6.18, in the
 * vendor APEX com.android.hardware.camera.provider.onyx. AOSP's
 * android.hardware.camera.provider@2.4-service gets the provider through
 * HIDL passthrough (dlopen of /vendor/lib64/hw/...-impl.so), which cannot
 * look into an APEX, so the provider is made here directly. libhardware
 * (APEX variant) finds camera.mt8168.so in the APEX's lib64/hw.
 *
 * It registers internal/0, the instance that the stock vendor manifest
 * declares for MediaTek's camerahalserver (which cannot run on 6.18 and is
 * disabled in the 6.18 vendor image).
 *
 * cameraserver takes only devices whose name has the provider's type
 * ("device@3.3/internal/0" for internal/0; CameraProviderManager addDevice:
 * "Device type legacy does not match provider type internal", test 352),
 * but LegacyCameraProviderImpl_2_4 names them ".../legacy/<id>". InternalNames
 * renames them on the way out (IDs, status callbacks) and back on the way in.
 */
#define LOG_TAG "onyx-camera-provider"

#include <cstring>
#include <string>

#include <CameraProvider_2_4.h>
#include <LegacyCameraProviderImpl_2_4.h>
#include <hidl/HidlTransportSupport.h>
#include <log/log.h>

using android::sp;
using android::hardware::hidl_string;
using android::hardware::hidl_vec;
using android::hardware::Return;
using android::hardware::Void;
using android::hardware::configureRpcThreadpool;
using android::hardware::joinRpcThreadpool;
using android::hardware::camera::common::V1_0::CameraDeviceStatus;
using android::hardware::camera::common::V1_0::Status;
using android::hardware::camera::common::V1_0::TorchModeStatus;
using android::hardware::camera::provider::V2_4::ICameraProvider;
using android::hardware::camera::provider::V2_4::ICameraProviderCallback;
using android::hardware::camera::provider::V2_4::implementation::CameraProvider;
using android::hardware::camera::provider::V2_4::implementation::LegacyCameraProviderImpl_2_4;

namespace {

constexpr char kLegacy[] = "/legacy/";
constexpr char kInternal[] = "/internal/";

// Replaces the first `from` in a device name ("device@3.3/legacy/0") with `to`.
std::string rename(const std::string& name, const char* from, const char* to) {
    std::string out = name;
    size_t at = out.find(from);
    if (at != std::string::npos) out.replace(at, strlen(from), to);
    return out;
}

std::string toInternal(const std::string& name) { return rename(name, kLegacy, kInternal); }
std::string toLegacy(const std::string& name) { return rename(name, kInternal, kLegacy); }

// cameraserver's callback, given to the legacy impl: renames its device names.
struct InternalNamesCallback : public ICameraProviderCallback {
    explicit InternalNamesCallback(const sp<ICameraProviderCallback>& cb) : mCb(cb) {}

    Return<void> cameraDeviceStatusChange(const hidl_string& name,
                                          CameraDeviceStatus status) override {
        return mCb->cameraDeviceStatusChange(toInternal(name), status);
    }
    Return<void> torchModeStatusChange(const hidl_string& name,
                                       TorchModeStatus status) override {
        return mCb->torchModeStatusChange(toInternal(name), status);
    }

  private:
    sp<ICameraProviderCallback> mCb;
};

// The IMPL of CameraProvider<>: the legacy impl with the provider's type in
// its device names.
struct InternalNames {
    bool isInitFailed() { return mImpl.isInitFailed(); }

    Return<Status> setCallback(const sp<ICameraProviderCallback>& callback) {
        return mImpl.setCallback(callback ? new InternalNamesCallback(callback) : nullptr);
    }
    Return<void> getVendorTags(ICameraProvider::getVendorTags_cb cb) {
        return mImpl.getVendorTags(cb);
    }
    Return<void> getCameraIdList(ICameraProvider::getCameraIdList_cb cb) {
        return mImpl.getCameraIdList([&](Status status, const hidl_vec<hidl_string>& names) {
            hidl_vec<hidl_string> out(names.size());
            for (size_t i = 0; i < names.size(); i++) out[i] = toInternal(names[i]);
            cb(status, out);
        });
    }
    Return<void> isSetTorchModeSupported(ICameraProvider::isSetTorchModeSupported_cb cb) {
        return mImpl.isSetTorchModeSupported(cb);
    }
    Return<void> getCameraDeviceInterface_V1_x(const hidl_string& name,
                                               ICameraProvider::getCameraDeviceInterface_V1_x_cb cb) {
        return mImpl.getCameraDeviceInterface_V1_x(toLegacy(name), cb);
    }
    Return<void> getCameraDeviceInterface_V3_x(const hidl_string& name,
                                               ICameraProvider::getCameraDeviceInterface_V3_x_cb cb) {
        return mImpl.getCameraDeviceInterface_V3_x(toLegacy(name), cb);
    }

  private:
    LegacyCameraProviderImpl_2_4 mImpl;
};

}  // namespace

int main() {
    // HIDL only: an APEX cannot link libbinder (Stability.cpp), and
    // libcamera's HAL talks to no binder service (AOSP's service opens
    // /dev/vndbinder for HALs that do).
    configureRpcThreadpool(6, true /* callerWillJoin */);

    sp<CameraProvider<InternalNames>> provider = new CameraProvider<InternalNames>();
    if (provider->isInitFailed()) {
        ALOGE("the camera HAL did not load");
        return 1;
    }
    if (provider->registerAsService("internal/0") != android::OK) {
        ALOGE("cannot register ICameraProvider/internal/0");
        return 1;
    }
    ALOGI("ICameraProvider/internal/0 registered");
    joinRpcThreadpool();
    return 1;
}
