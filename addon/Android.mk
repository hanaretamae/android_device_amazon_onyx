# SPDX-License-Identifier: Apache-2.0
#
# The vendor addon (docs/adr/0005-stock-vendor-with-addon.md, G3-u Step 2e of
# docs/PORTING_PLAN.md): make-onyx-g3-addon.py packs the files of
# vendor-addon.txt into $(PRODUCT_OUT)/onyx-vendor-addon.img. As a radio
# image it goes into the target files (RADIO/), and releasetools.py writes it
# to the metadata partition (docs/adr/0008). The files come from $OUT/vendor
# (the modules of the phony onyx-vendor-addon, Android.bp), from this device
# directory, and the connectivity modules from the prebuilt kernel project,
# whose kernel release they must carry.

LOCAL_PATH := $(call my-dir)

ifeq ($(TARGET_DEVICE),onyx)
ifneq ($(ONYX_G3_KERNEL_DIR),)

onyx_addon_dir := $(patsubst %/addon,%,$(LOCAL_PATH))
onyx_addon_list := $(LOCAL_PATH)/vendor-addon.txt
onyx_addon_conn := $(ONYX_G3_KERNEL_DIR)/vendor-modules
# The files of the list: $(TARGET_OUT_VENDOR)/<path>, or the <source>.
onyx_addon_inputs := $(shell awk '!/^[[:space:]]*(\#|$$)/ && $$1 !~ /\/$$/ \
    { print ($$5 == "" ? "V" $$1 : "S" $$5) }' $(onyx_addon_list))
onyx_addon_deps := \
    $(patsubst V/%,$(TARGET_OUT_VENDOR)/%,$(filter V/%,$(onyx_addon_inputs))) \
    $(subst $${ONYX_CONN_MODULES},$(onyx_addon_conn),\
        $(patsubst S%,$(onyx_addon_dir)/%,$(filter-out S$${%,$(filter S%,$(onyx_addon_inputs)))) \
        $(patsubst S%,%,$(filter S$${%,$(onyx_addon_inputs))))

ONYX_G3_VENDOR_ADDON := $(PRODUCT_OUT)/onyx-vendor-addon.img
INSTALLED_RADIOIMAGE_TARGET += $(ONYX_G3_VENDOR_ADDON)

$(ONYX_G3_VENDOR_ADDON): PRIVATE_TOOL := $(LOCAL_PATH)/make-onyx-g3-addon.py
$(ONYX_G3_VENDOR_ADDON): PRIVATE_LIST := $(onyx_addon_list)
$(ONYX_G3_VENDOR_ADDON): PRIVATE_DIR := $(onyx_addon_dir)
$(ONYX_G3_VENDOR_ADDON): PRIVATE_CONN := $(onyx_addon_conn)
$(ONYX_G3_VENDOR_ADDON): PRIVATE_RELEASE := $(ONYX_G3_KERNEL_DIR)/include/config/kernel.release
$(ONYX_G3_VENDOR_ADDON): $(LOCAL_PATH)/make-onyx-g3-addon.py $(onyx_addon_list) \
        $(onyx_addon_deps) $(ONYX_G3_KERNEL_DIR)/SHA256SUMS \
        $(HOST_OUT_EXECUTABLES)/mkfs.erofs $(HOST_OUT_EXECUTABLES)/fsck.erofs
	ONYX_CONN_MODULES=$(PRIVATE_CONN) ONYX_KERNEL_RELEASE=$$(cat $(PRIVATE_RELEASE)) \
	MKFS_EROFS=$(HOST_OUT_EXECUTABLES)/mkfs.erofs FSCK_EROFS=$(HOST_OUT_EXECUTABLES)/fsck.erofs \
	python3 $(PRIVATE_TOOL) $(PRIVATE_LIST) $(TARGET_OUT_VENDOR) $(PRIVATE_DIR) $@

endif
endif
