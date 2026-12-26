#
# Copyright (C) 2024-2026 The Android Open Source Project
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# TWRP device configuration for Sharp AQUOS R2 compact
#   codename : Pucci / pucci
#   model    : 803SH (SG803SH), S2003 firmware, Android 11
#   platform : Qualcomm SDM845 (Snapdragon 845), UFS, A/B
#
# Facts taken from the physical device (fastboot getvar all / GPT dump):
#   * A/B device, current-slot a, slot-count 2, no "recovery" partition
#     -> recovery lives inside the boot partition (recovery-as-boot)
#   * boot_a/boot_b 64 MiB, dtbo_a/b 8 MiB, vbmeta_a/b 64 KiB
#   * super is *retrofitted* on odm(512M)+product(1536M)+system(2560M)+vendor(1024M)
#     with liblp metadata stored on "system" (androidboot.super_partition=system)
#   * system_a / userdata report ext4, everything else raw
#
# Base tree: HuTao77-Studio/twrp_device_sharp_Pucci (Apache-2.0), retargeted to
# TWRP android-12.1, retrofit dynamic partitions and recovery-as-boot.
#

DEVICE_PATH := device/sharp/Pucci

# ---------------------------------------------------------------------------
# Build environment
# ---------------------------------------------------------------------------
ALLOW_MISSING_DEPENDENCIES := true
BUILD_BROKEN_DUP_RULES := true
BUILD_BROKEN_ELF_PREBUILT_PRODUCT_COPY_FILES := true

# ---------------------------------------------------------------------------
# Architecture (Snapdragon 845 = 4x Kryo 385 Gold + 4x Kryo 385 Silver)
# ---------------------------------------------------------------------------
TARGET_ARCH := arm64
TARGET_ARCH_VARIANT := armv8-a
TARGET_CPU_ABI := arm64-v8a
TARGET_CPU_ABI2 :=
TARGET_CPU_VARIANT := kryo
TARGET_CPU_VARIANT_RUNTIME := kryo385

TARGET_2ND_ARCH := arm
TARGET_2ND_ARCH_VARIANT := armv8-a
TARGET_2ND_CPU_ABI := armeabi-v7a
TARGET_2ND_CPU_ABI2 := armeabi
TARGET_2ND_CPU_VARIANT := cortex-a53
TARGET_2ND_CPU_VARIANT_RUNTIME := kryo385

TARGET_USES_64_BIT_BINDER := true
TARGET_SUPPORTS_64_BIT_APPS := true

# ---------------------------------------------------------------------------
# Bootloader / platform
# ---------------------------------------------------------------------------
TARGET_BOOTLOADER_BOARD_NAME := Pucci
TARGET_NO_BOOTLOADER := true
TARGET_BOARD_PLATFORM := sdm845
TARGET_BOARD_PLATFORM_GPU := qcom-adreno630
QCOM_BOARD_PLATFORMS += sdm845

# Qualcomm ABL is UEFI based ("fastboot getvar kernel" -> uefi)
TARGET_USES_UEFI := true

# OTA asserts / recovery.prop
TARGET_OTA_ASSERT_DEVICE := Pucci,SG803SH,803SH

# ---------------------------------------------------------------------------
# Kernel (prebuilt, stock Sharp 4.9.112-perf + appended DTB)
# ---------------------------------------------------------------------------
BOARD_KERNEL_CMDLINE := \
	androidboot.configfs=true \
	androidboot.console=ttyMSM0 \
	androidboot.hardware=qcom \
	androidboot.selinux=permissive \
	androidboot.usbcontroller=a600000.dwc3 \
	androidboot.boot_devices=soc/1d84000.ufshc \
	androidboot.init_fatal_reboot_target=recovery \
	androidboot.super_partition=system \
	ehci-hcd.park=3 \
	firmware_class.path=/vendor/firmware_mnt/image \
	loop.max_part=7 \
	lpm_levels.sleep_disabled=1 \
	msm_rtb.filter=0x237 \
	pucci_reboot_log=1 \
	service_locator.enable=1 \
	swiotlb=2048 \
	video=vfb:640x400,bpp=32,memsize=3072000

BOARD_KERNEL_BASE := 0x00000000
BOARD_KERNEL_PAGESIZE := 4096
BOARD_RAMDISK_OFFSET := 0x01000000
BOARD_KERNEL_TAGS_OFFSET := 0x00000100
BOARD_BOOTIMG_HEADER_VERSION := 1
BOARD_MKBOOTIMG_ARGS += --header_version $(BOARD_BOOTIMG_HEADER_VERSION)
BOARD_MKBOOTIMG_ARGS += --ramdisk_offset $(BOARD_RAMDISK_OFFSET)
BOARD_MKBOOTIMG_ARGS += --tags_offset $(BOARD_KERNEL_TAGS_OFFSET)

BOARD_KERNEL_IMAGE_NAME := Image.gz-dtb
TARGET_FORCE_PREBUILT_KERNEL := true
# Must match the kernel the device actually runs: the flashed dtbo.img (dtbo_idx=9)
# has 12 overlays whose 158 fixups all resolve against the 4.19.325 DT but 8 of them
# (cpu*_isolate, q6core, pm8998_clkdiv, cpu*_cpu_ddr_latfloor) do NOT exist in the
# stock 4.9.112 DT, so fdt_overlay_apply fails and the board nodes (panel, touch)
# never appear. Image.gz-dtb (4.9) is kept only as the stock fallback.
TARGET_PREBUILT_KERNEL := $(DEVICE_PATH)/prebuilt/Image.gz-dtb-4.19

# DTB is appended to the kernel image (Image.gz-dtb), no separate dtb in boot.img.
# Do NOT define BOARD_INCLUDE_DTB_IN_BOOTIMG at all: build/make uses "ifdef", so
# even an empty/false value would make boot.img depend on a dtb.img that only a
# kernel build could produce.
BOARD_KERNEL_SEPARATED_DTBO := false

# ---------------------------------------------------------------------------
# Partitions (sizes from the device GPT)
# ---------------------------------------------------------------------------
BOARD_FLASH_BLOCK_SIZE := 262144 # (BOARD_KERNEL_PAGESIZE * 64)

BOARD_BOOTIMAGE_PARTITION_SIZE := 67108864       # 0x04000000
BOARD_DTBOIMG_PARTITION_SIZE := 8388608          # 0x00800000
BOARD_VBMETAIMAGE_PARTITION_SIZE := 65536        # 0x00010000
BOARD_USERDATAIMAGE_PARTITION_SIZE := 50392420352 # 0x0BBB9F5000
BOARD_USERDATAIMAGE_FILE_SYSTEM_TYPE := ext4

TARGET_USERIMAGES_USE_EXT4 := true
TARGET_COPY_OUT_VENDOR := vendor
TARGET_COPY_OUT_ODM := odm
TARGET_COPY_OUT_PRODUCT := product
TARGET_COPY_OUT_SYSTEM_EXT := system_ext

# Only recovery is built, but the makefiles still validate the image config of
# every partition that TARGET_COPY_OUT_* points at.
BOARD_SYSTEMIMAGE_FILE_SYSTEM_TYPE := ext4
BOARD_SYSTEMEXTIMAGE_FILE_SYSTEM_TYPE := ext4
BOARD_SYSTEM_EXTIMAGE_FILE_SYSTEM_TYPE := ext4
BOARD_PRODUCTIMAGE_FILE_SYSTEM_TYPE := ext4
BOARD_VENDORIMAGE_FILE_SYSTEM_TYPE := ext4
BOARD_ODMIMAGE_FILE_SYSTEM_TYPE := ext4

# Retrofit dynamic partitions: one logical "super" spread over four physical
# partitions. Kept in sync with the ROM/firmware so that tools which rebuild
# super_empty or compute sizes behave.
BOARD_SUPER_PARTITION_BLOCK_DEVICES := odm product system vendor
BOARD_SUPER_PARTITION_METADATA_DEVICE := system
BOARD_SUPER_PARTITION_ODM_DEVICE_SIZE := 536870912      # 512 MiB
BOARD_SUPER_PARTITION_PRODUCT_DEVICE_SIZE := 1610612736 # 1536 MiB
BOARD_SUPER_PARTITION_SYSTEM_DEVICE_SIZE := 2684354560  # 2560 MiB
BOARD_SUPER_PARTITION_VENDOR_DEVICE_SIZE := 1073741824  # 1024 MiB
BOARD_SUPER_PARTITION_SIZE := 5905580032                # 5632 MiB
BOARD_SUPER_PARTITION_GROUPS := sharp_dynamic_partitions
BOARD_SHARP_DYNAMIC_PARTITIONS_PARTITION_LIST := odm product system system_ext vendor
BOARD_SHARP_DYNAMIC_PARTITIONS_SIZE := 5901385728       # - 4 MiB overhead

# ---------------------------------------------------------------------------
# Recovery
# ---------------------------------------------------------------------------
# There is no recovery partition: TWRP is built as a boot image and flashed to
# boot_a/boot_b (same scheme the stock firmware and the custom ROM use).
BOARD_USES_RECOVERY_AS_BOOT := true
TARGET_NO_RECOVERY := true
TARGET_RECOVERY_FSTAB := $(DEVICE_PATH)/recovery/root/system/etc/recovery.fstab

BOARD_HAS_LARGE_FILESYSTEM := true
BOARD_HAS_NO_SELECT_BUTTON := true
BOARD_SUPPRESS_SECURE_ERASE := true

# Encryption / decryption
TW_INCLUDE_CRYPTO := true
TW_INCLUDE_CRYPTO_FBE := true
BOARD_USES_QCOM_FBE_DECRYPTION := true
PLATFORM_SECURITY_PATCH := 2099-12-31
VENDOR_SECURITY_PATCH := 2099-12-31
PLATFORM_VERSION := 16.1.0

# Verified boot (device is unlocked, verity still enabled -> disable checks)
BOARD_AVB_ENABLE := true
BOARD_AVB_MAKE_VBMETA_IMAGE_ARGS += --flags 3

# GPT utilities for Qualcomm slot handling
BOARD_PROVIDES_GPTUTILS := true

# ---------------------------------------------------------------------------
# TWRP flags
# ---------------------------------------------------------------------------
TW_THEME := portrait_hdpi
TW_EXTRA_LANGUAGES := true
TW_EXCLUDE_DEFAULT_USB_INIT := true
TW_EXCLUDE_SUPERSU := true
TW_EXCLUDE_TWRPAPP := true
TW_INCLUDE_NTFS_3G := true
TW_INCLUDE_FUSE_EXFAT := true
TW_INCLUDE_FUSE_NTFS := true
TW_INCLUDE_REPACKTOOLS := true
TW_INCLUDE_RESETPROP := true
TW_INCLUDE_FASTBOOTD := true
TW_HAS_EDL_MODE := true
TW_USE_TOOLBOX := true
TW_USE_LEDS_HAPTICS := true
TW_NO_SCREEN_BLANK := true
TW_NO_USB_STORAGE := true
TW_INPUT_BLACKLIST := "hbtp_vm"
TW_MAX_BRIGHTNESS := 1024
TW_DEFAULT_BRIGHTNESS := 225
TW_BRIGHTNESS_PATH := "/sys/class/backlight/panel0-backlight/brightness"
TARGET_RECOVERY_PIXEL_FORMAT := "BGRA_8888"

# 1080x2280 panel, notch -> offset the theme a bit
TARGET_SCREEN_HEIGHT := 2280
TARGET_SCREEN_WIDTH := 1080

# Debugging
TWRP_INCLUDE_LOGCAT := true
TARGET_USES_LOGD := true

# Use mke2fs to create ext4 images
TARGET_USES_MKE2FS := true
