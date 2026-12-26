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

# Inherit from the common Open Source product configuration
$(call inherit-product, $(SRC_TARGET_DIR)/product/base.mk)

LOCAL_PATH := device/sharp/Pucci

# Hardware platform
PRODUCT_PLATFORM := sdm845

# A/B support
AB_OTA_UPDATER := true

# Partitions that live in the A/B updater (all have _a/_b on this device)
AB_OTA_PARTITIONS += \
    boot \
    dtbo \
    odm \
    product \
    system \
    system_ext \
    vbmeta \
    vendor

# Resolution / theme offsets (1080x2280, notch on top)
TARGET_SCREEN_HEIGHT := 2280
TARGET_SCREEN_WIDTH := 1080
TW_Y_OFFSET := 110
TW_H_OFFSET := -180

# Soong namespaces
PRODUCT_SOONG_NAMESPACES += \
    $(LOCAL_PATH)

# Extra modules inside the recovery ramdisk
TARGET_RECOVERY_DEVICE_MODULES += \
    android.hidl.base@1.0 \
    libcap \
    libion

# Host side tool needed by the recovery UI (ICU for translations)
PRODUCT_HOST_PACKAGES += \
    libandroidicu

# Hack: pretend the vendor is current so that decryption does not bail out
PRODUCT_PROPERTY_OVERRIDES += \
    ro.vendor.build.security_patch=2099-12-31 \
    vendor.gatekeeper.disable_spu=true
