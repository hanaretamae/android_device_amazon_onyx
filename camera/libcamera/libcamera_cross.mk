# SPDX-License-Identifier: MIT
# Adapted from Mesa's android/mesa3d_cross.mk (Copyright (C) 2021 GlobalLogic
# Ukraine, Roman Stratiienko; MIT): build libcamera with meson, using the
# compiler, flags and link line that AOSP's make internals prepare for a dummy
# shared library with the same dependencies.

MY_PATH := $(call my-dir)

AOSP_ABSOLUTE_PATH := $(realpath .)
define relative-to-absolute
$(if $(patsubst /%,,$1),$(AOSP_ABSOLUTE_PATH)/$1,$1)
endef

LOCAL_MODULE_CLASS := SHARED_LIBRARIES
LOCAL_MODULE := libcamera.meson.dummy.$(LOCAL_MULTILIB)

m_dummy := $(local-generated-sources-dir)/dummy.c
$(m_dummy):
	mkdir -p $(dir $@)
	touch $@

LOCAL_GENERATED_SOURCES := $(m_dummy)
LOCAL_VENDOR_MODULE := true

include $(BUILD_SHARED_LIBRARY)

LOCAL_PATH := $(MY_PATH)

link_deps := \
	$(built_static_libraries) \
	$(built_shared_libraries) \
	$(built_whole_libraries) \
	$(strip $(all_objects)) \
	$(my_target_libatomic) \
	$(my_target_libcrt_builtins) \
	$(my_target_crtbegin_so_o) \
	$(my_target_crtend_so_o)

LC_TARGET_PREFIX := $(my_2nd_arch_prefix)
# Where libcamera is installed on the device: its configuration
# (etc/libcamera: camera_hal.yaml, configuration.yaml) and default module
# paths are relative to it. /system for the handover overlay's tests.
LIBCAMERA_PREFIX ?= /vendor
# lib64 for an APEX: libhardware looks for camera.<board>.so in lib64/hw.
LIBCAMERA_LIBDIR ?= lib
LC_MESON_OUT_DIR := $($(LC_TARGET_PREFIX)TARGET_OUT_INTERMEDIATES)/MESON_LIBCAMERA
LC_MESON_GEN_DIR := $(LC_MESON_OUT_DIR)_GEN
LC_MESON_GEN_FILES_TARGET := $(LC_MESON_GEN_DIR)/.timestamp

LC_MESON_GEN_NINJA := \
	cd $(LC_MESON_OUT_DIR) && PATH=/usr/bin:/usr/local/bin:$$PATH meson setup ./build \
	--cross-file $(call relative-to-absolute,$(LC_MESON_GEN_DIR))/aosp_cross \
	--buildtype=release \
	--wrap-mode=nodownload \
	--prefix=$(LIBCAMERA_PREFIX) --libdir=$(LIBCAMERA_LIBDIR) --libexecdir=libexec --sysconfdir=etc --datadir=share \
	-Dandroid=enabled -Dandroid_platform=generic \
	-Dpipelines=simple -Dipas=simple \
	-Dcam=disabled -Dqcam=disabled -Dgstreamer=disabled -Dv4l2=false \
	-Dlc-compliance=disabled -Ddocumentation=disabled -Dtest=false \
	-Dtracing=disabled -Dudev=disabled -Dpycamera=disabled \
	-Dsoftisp-gpu=enabled -Dlibunwind=disabled -Dlibdw=disabled \
	-Drpi-awb-nn=disabled -Dwerror=false \
	$(BOARD_LIBCAMERA_MESON_ARGS)

LC_MESON_BUILD := PATH=/usr/bin:/bin:/sbin:$$PATH ninja -C $(LC_MESON_OUT_DIR)/build

$(LC_MESON_GEN_FILES_TARGET): LC_MESON_CPU_FAMILY := $(subst arm64,aarch64,$(TARGET_$(LC_TARGET_PREFIX)ARCH))

define lc-create-pkgconfig
echo -e "Name: $2" \
	"\nDescription: $2" \
	"\nVersion: $3" > $1/$2.pc

endef

$(LC_MESON_GEN_FILES_TARGET): PRIVATE_GLOBAL_C_INCLUDES := $(my_target_global_c_includes)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_GLOBAL_C_SYSTEM_INCLUDES := $(my_target_global_c_system_includes)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_2ND_ARCH_VAR_PREFIX := $(LC_TARGET_PREFIX)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_CC := $(my_cc)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_CXX := $(my_cxx)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_CONLYFLAGS := $(my_conlyflags)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_CFLAGS := $(my_cflags)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_CPPFLAGS := $(my_cppflags)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_CFLAGS_NO_OVERRIDE := $(my_cflags_no_override)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_CPPFLAGS_NO_OVERRIDE := $(my_cppflags_no_override)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_RTTI_FLAG := $(LOCAL_RTTI_FLAG)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_DEBUG_CFLAGS := $(debug_cflags)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_C_INCLUDES := $(my_c_includes)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_IMPORTED_INCLUDES := $(imported_includes)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_LDFLAGS := $(my_ldflags)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_LDLIBS := $(my_ldlibs)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_ALL_SHARED_LIBRARIES := $(built_shared_libraries)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_ALL_STATIC_LIBRARIES := $(built_static_libraries)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_ALL_WHOLE_STATIC_LIBRARIES := $(built_whole_libraries)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_ALL_OBJECTS := $(strip $(all_objects))
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_ARM_CFLAGS := $(normal_objects_cflags)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_TARGET_GLOBAL_CFLAGS := $(my_target_global_cflags)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_TARGET_GLOBAL_CONLYFLAGS := $(my_target_global_conlyflags)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_TARGET_GLOBAL_CPPFLAGS := $(my_target_global_cppflags)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_TARGET_GLOBAL_LDFLAGS := $(my_target_global_ldflags)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_TARGET_LIBCRT_BUILTINS := $(my_target_libcrt_builtins)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_TARGET_LIBATOMIC := $(my_target_libatomic)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_TARGET_CRTBEGIN_SO_O := $(my_target_crtbegin_so_o)
$(LC_MESON_GEN_FILES_TARGET): PRIVATE_TARGET_CRTEND_SO_O := $(my_target_crtend_so_o)

# Meson puts its own --start-group around the link line, so the static
# libraries are listed in an order that needs no group (libyuv before libjpeg).
define lc-lld-flags
  -nostdlib \
  $(PRIVATE_TARGET_CRTBEGIN_SO_O) \
  $(PRIVATE_ALL_OBJECTS) \
  $(PRIVATE_ALL_STATIC_LIBRARIES) \
  $(PRIVATE_TARGET_LIBCRT_BUILTINS) \
  $(PRIVATE_TARGET_LIBATOMIC) \
  $(PRIVATE_TARGET_GLOBAL_LDFLAGS) \
  $(PRIVATE_LDFLAGS) \
  $(PRIVATE_ALL_SHARED_LIBRARIES) \
  $(PRIVATE_TARGET_CRTEND_SO_O) \
  $(PRIVATE_LDLIBS)
endef

define lc-lld-flags-cleaned
  $(patsubst -Wl$(comma)--build-id=%,, \
  $(subst prebuilts/,$(AOSP_ABSOLUTE_PATH)/prebuilts/, \
  $(subst $(OUT_DIR)/,$(call relative-to-absolute,$(OUT_DIR))/, \
  $(subst -Wl$(comma)--fatal-warnings,, \
  $(subst -Wl$(comma)--no-undefined-version,, \
  $(subst -Wl$(comma)--gc-sections,, \
  $(patsubst %dummy.o,, \
    $(lc-lld-flags))))))))
endef

define lc-cpp-flags
  $(PRIVATE_TARGET_GLOBAL_CFLAGS) \
  $(PRIVATE_TARGET_GLOBAL_CPPFLAGS) \
  $(PRIVATE_ARM_CFLAGS) \
  $(PRIVATE_CFLAGS) \
  $(PRIVATE_CPPFLAGS) \
  $(PRIVATE_DEBUG_CFLAGS) \
  $(PRIVATE_CFLAGS_NO_OVERRIDE) \
  $(PRIVATE_CPPFLAGS_NO_OVERRIDE)
endef

define lc-c-flags
  $(PRIVATE_TARGET_GLOBAL_CFLAGS) \
  $(PRIVATE_TARGET_GLOBAL_CONLYFLAGS) \
  $(PRIVATE_ARM_CFLAGS) \
  $(PRIVATE_CFLAGS) \
  $(PRIVATE_CONLYFLAGS) \
  $(PRIVATE_DEBUG_CFLAGS) \
  $(PRIVATE_CFLAGS_NO_OVERRIDE)
endef

# libcamera is C++20 and needs RTTI-free code to stay as it is: drop the
# language standard and the RTTI flag that AOSP adds, and all warnings.
define lc-filter-c-flags
  $(filter-out -std=gnu++17 -std=gnu++14 -std=gnu++2a -std=gnu99 -std=gnu11 -std=gnu17 -fno-rtti -fno-exceptions \
    -enable-trivial-auto-var-init-zero-knowing-it-will-be-removed-from-clang \
    -ftrivial-auto-var-init=zero, \
    $(patsubst -W%,, $1))
endef

define lc-nospace-includes
  $(subst $(space)-isystem$(space),$(space)-isystem, \
  $(subst $(space)-I$(space),$(space)-I, \
  $(strip $(c-includes))))
endef

define lc-abs-include
$(strip \
  $(if $(patsubst -I%,,$1),\
    $(if $(patsubst -isystem/%,,$1),\
      $(subst -isystem,-isystem$(AOSP_ABSOLUTE_PATH)/,$1),\
      $1\
    ),\
    $(if $(patsubst -I/%,,$1),\
      $(subst -I,-I$(AOSP_ABSOLUTE_PATH)/,$1),\
      $1\
    )\
  )
)
endef

$(LC_MESON_GEN_FILES_TARGET): LC_MESON_GEN_DIR := $(LC_MESON_GEN_DIR)
$(LC_MESON_GEN_FILES_TARGET): $(sort $(shell find -L $(LIBCAMERA_TOP) -not -path '*/\.*'))
	mkdir -p $(dir $@)
	echo -e "[properties]\n" \
		"c_args = [$(foreach flag,$(call lc-filter-c-flags,$(lc-c-flags)),'$(flag)', ) \
			$(foreach inc,$(lc-nospace-includes),'$(call lc-abs-include,$(inc))', )'']\n" \
		"cpp_args = [$(foreach flag,$(call lc-filter-c-flags,$(lc-cpp-flags)),'$(flag)', ) \
			$(foreach inc,$(lc-nospace-includes),'$(call lc-abs-include,$(inc))', )'']\n" \
		"c_link_args = [$(foreach flag, $(lc-lld-flags-cleaned),'$(flag)',)'']\n" \
		"cpp_link_args = [$(foreach flag, $(lc-lld-flags-cleaned),'$(flag)',)'']\n" \
		"needs_exe_wrapper = true\n" \
		"[binaries]\n" \
		"ar = '$(AOSP_ABSOLUTE_PATH)/$($($(LC_TARGET_PREFIX))TARGET_AR)'\n" \
		"strip = '$(call relative-to-absolute,$(LLVM_PREBUILTS_PATH))/llvm-strip'\n" \
		"c = [$(foreach arg,$(PRIVATE_CC),'$(subst prebuilts/,$(AOSP_ABSOLUTE_PATH)/prebuilts/,$(arg))',)'']\n" \
		"cpp = [$(foreach arg,$(PRIVATE_CXX),'$(subst prebuilts/,$(AOSP_ABSOLUTE_PATH)/prebuilts/,$(arg))',)'']\n" \
		"c_ld = 'lld'\n" \
		"cpp_ld = 'lld'\n\n" \
		"pkg-config = ['env', 'PKG_CONFIG_PATH=', 'PKG_CONFIG_LIBDIR=' + '$(call relative-to-absolute,$(LC_MESON_GEN_DIR))', '/usr/bin/pkg-config']\n\n" \
		"[host_machine]\n" \
		"system = 'android'\n" \
		"cpu_family = '$(LC_MESON_CPU_FAMILY)'\n" \
		"cpu = '$(LC_MESON_CPU_FAMILY)'\n" \
		"endian = 'little'" > $(dir $@)/aosp_cross
	$(foreach pkg, $(LIBCAMERA_GEN_PKGCONFIGS), $(call lc-create-pkgconfig,$(dir $@),$(word 1, $(subst :, ,$(pkg))),$(word 2, $(subst :, ,$(pkg)))))
	touch $@

$(LC_MESON_OUT_DIR)/.build.timestamp: LC_MESON_GEN_NINJA := $(LC_MESON_GEN_NINJA)
$(LC_MESON_OUT_DIR)/.build.timestamp: LC_MESON_BUILD := $(LC_MESON_BUILD)
$(LC_MESON_OUT_DIR)/.build.timestamp: $(LC_MESON_GEN_FILES_TARGET) $(link_deps)
	rm -rf $(dir $@)
	mkdir -p $(dir $@)/build
	# Meson updates timestamps in the source directory: build from a copy.
	cp -r $(LIBCAMERA_TOP)/* $(dir $@)
	$(LC_MESON_GEN_NINJA)
	$(LC_MESON_BUILD)
	touch $@

$(LC_MESON_OUT_DIR)/install/.install.timestamp: LC_MESON_BUILD := $(LC_MESON_BUILD)
$(LC_MESON_OUT_DIR)/install/.install.timestamp: $(LC_MESON_OUT_DIR)/.build.timestamp
	rm -rf $(dir $@)
	mkdir -p $(dir $@)
	# Stripped, as the IPA modules' signatures cover the installed files.
	cd $(LC_MESON_OUT_DIR)/build && PATH=/usr/bin:/bin:/sbin:$$PATH meson install --strip --destdir $(call relative-to-absolute,$(dir $@))
	touch $@

.PHONY: libcamera-meson
libcamera-meson: $(LC_MESON_OUT_DIR)/install/.install.timestamp
