# 让 `/data` 可读：在 vendor 里关闭 FBE（已实测流程）

> 适用：Sharp AQUOS R2 compact 803SH / MikuUI 17（Android 17 基底）
> 结果：`ro.crypto.state=unsupported`，Android 与 TWRP 双向读写 `/sdcard` 正常
> 代价：失去静态加密（完全可逆，见末尾）

---

## 1. 现象

进入 TWRP 后 `/sdcard` 内容为乱码，`/data` 无法以可用状态挂载。

`/tmp/recovery.log` 关键行：

```
TW_INCLUDE_CRYPTO := true                          <- 加解密功能已编入
I:FBE contents 'ice', filenames 'aes-256-cts'      <- 识别到 FBE
I:Processing '/metadata'
File Based Encryption is present
fscrypt_initialize_systemwide_keys returned fail   <- x3，第一步即失败
```

进程与挂载状态：

| 项 | 实测 |
|---|---|
| `hwservicemanager` | 运行中 |
| `vndservicemanager` | 运行中 |
| **keymaster 服务进程** | **不存在** |
| `/vendor` | 未挂载 |

手工拉起设备自带的 4.0 服务：

```
$ /vendor/bin/hw/android.hardware.keymaster@4.0-service-qti
get_version status failed
```

排除过程：挂上 `/vendor` 仍失败；`by-name/modem` 不存在（只有 `modem_a`），改用 `modem_a` 挂 firmware 仍失败；`mount --bind` 到 `/vendor/firmware_mnt` 后仍失败。

dmesg 旁证：

```
SELinux: Context u:object_r:hal_keymaster_qti_exec:s0 is not valid (left unmapped)
```

---

## 2. 失败链条

```
基底带的是 enchilada 的 keymaster 3.0 实现/服务
        ↓
设备实际是 keymaster 4.0（TEE / QSEE）
        ↓
recovery 里 4.0 服务 get_version 失败（sepolicy 缺上下文 + 服务/固件时序不完整）
        ↓
没有任何 keymaster 服务可用
        ↓
fscrypt_initialize_systemwide_keys 失败
        ↓
/data 无法解密，/sdcard 乱码
```

## 3. 三个被推翻的假设

1. **"设备用 KeyMint AIDL" —— 错。**
   vendor 只有 HIDL：`android.hardware.keymaster@4.0::IKeymasterDevice/default`（hwbinder）、
   `/vendor/bin/hw/android.hardware.keymaster@4.0-service-qti`；`/vendor/bin/hw/` 里没有任何 keymint 服务。

2. **"换 A12.1 基底能解决" —— 无效。**
   对比 A11 与 A12.1 两个 ramdisk：A12.1 确实新增了 `android.hardware.security.keymint-V1-ndk_platform.so`、`libkeymint*.so`、`keystore2`，但**两者的 QTI 服务端实现完全相同，都是 `android.hardware.keymaster@3.0-impl-qti.so`**。设备只有 HIDL 4.0、且服务端在 recovery 里根本起不来，AIDL 能力没有对象可用。

3. **"有 metadata 加密需要解" —— 也没有。**
   `/vendor/etc/fstab.qcom` 里 `/data` 只写了 `fileencryption=...`，**没有** `metadata_encryption=` / `keydirectory=`；把 logdump 挂成 `/metadata` 后只有 `aconfig`/`apex`/`bootstat`/`gsi`，没有 `vold/metadata_encryption/`。
   顺带澄清：Sharp 把 `/metadata` 放在 **logdump** 分区上，`by-name/metadata` 是另一个分区。

---

## 4. 为什么必须"改原厂 fstab + 离线改镜像"

### 4.1 init 只认 vendor 里那一份

Android 的 `init` / `fs_mgr` 读的是 **`/vendor/etc/fstab.qcom`**（走 `/dev/block/by-name/vendor_a` 或 `mapper/vendor_a`）。TWRP 自己的 `recovery.fstab` 只影响 TWRP，不影响系统怎么挂 `/data`。所以要改变"data 是否加密"，只能改 vendor 里的这一份。

### 4.2 必须以原厂文件为基线，不能自己重写

`/data` 那一行除了 `fileencryption=`，还带 `formattable`、`quota`、`project_quota`、`checkpoint=` 等标志。这些标志决定 init 在 data 不可挂载时能否**自动 mkfs**。自己手写一份精简 fstab 会丢掉 `formattable`，结果是 init 不会格式化，直接 `init_fatal_reboot_target`。

本仓库 `docs/fstab.qcom.fbe-off` 就是**原厂文件的原文**（6,338 B，sha256 `1d5674a41e44f810b1247da66ca4305e98cf5d1cf1f957a6eabd6162f3e2a99b`），唯一改动是把 `/data` 行里的 `fileencryption=aes-256-xts:aes-256-cts:v2,` 去掉。原厂原件 6,380 B 可自行从 vendor 镜像里取出来比对。

### 4.3 vendor 是满盘，只能离线改

实测 vendor 分区 **705M/705M，仅 552 个空闲块、9 个空闲 inode**。在 TWRP 或 Android 里对 `/vendor` 做 `cp`/`sed`/`adb push` 会因 ENOSPC 失败，**并且会把目标文件截成 0 字节**（`sed -i` 是先截断再写）。内核层无法完成替换，只能**离线改镜像 + 整盘 raw 回写**。

### 4.4 `adb remount` 的 overlay 不可信

本次实验中，改动一度"看起来生效了"，实际是落进了 `adb remount` 建立的 overlay 临时层（upperdir 在 `/mnt/scratch`，非持久），重启或清 data 后回落到分区原件——证据是文件大小恢复为 6,380 字节、`mtime` 精确等于 ROM 构建时间、`.bak` 一并消失。

---

## 5. 完整流程

### 5.0 前置：先解除 FRP

FRP（Factory Reset Protection）凭据存在 `frp` 分区的 persistent data block 中，**不在 `/data` 里**，清 data 不会清除它。

1. 在**能正常开机的 Android** 里：设置 → 账号 → **移除所有账号**；
2. 尽量先关闭锁屏密码/图案再移账号；
3. 重启一次，**确认不再出现任何验证界面** —— 这是判定 disarm 成功的唯一标准。

> 本仓库**不提供任何 FRP 绕过手段**。

### 5.1 离线改镜像

```sh
# 取一份干净的原厂 vendor 镜像（从官方 OTA 提取，或用 EDL/dd 从 vendor_a 读出）
cp vendor.img fbeoff_vendor.img

e2fsck -f -y fbeoff_vendor.img
debugfs -w -R "rm /etc/fstab.qcom" fbeoff_vendor.img
debugfs -w -R "write fstab.qcom.fbe-off /etc/fstab.qcom" fbeoff_vendor.img
debugfs -w -R "sif /etc/fstab.qcom mode 0100644" fbeoff_vendor.img
debugfs -w -R "sif /etc/fstab.qcom uid 0" fbeoff_vendor.img
debugfs -w -R "sif /etc/fstab.qcom gid 0" fbeoff_vendor.img
e2fsck -fn fbeoff_vendor.img       # 必须零错误
sha256sum fbeoff_vendor.img        # 记录，回写前后比对
```

### 5.2 回写 vendor + 立刻清 data（同一个会话内完成）

```sh
# TWRP 内
adb push fbeoff_vendor.img /tmp/fv.img
adb shell 'sha256sum /tmp/fv.img'                      # 必须与本机一致

adb shell 'umount /vendor; dd if=/tmp/fv.img of=/dev/block/mapper/vendor_a bs=4M conv=fsync; sync'
adb shell 'mount -t ext4 -o ro /dev/block/mapper/vendor_a /vendor'
adb shell 'wc -c /vendor/etc/fstab.qcom'                # 期望 6338
adb shell 'grep -c fileencryption /vendor/etc/fstab.qcom'  # 期望 0

# 立刻清 data —— 不能留到下次会话
adb shell 'umount /data; dd if=/dev/zero of=/dev/block/by-name/userdata bs=1M count=64 conv=fsync; sync'
```

只清头部 64 MiB 就够了：超级块 + 块组描述符被清零后，`fs_mgr` 判定 data 不可挂载，且该行带 `formattable`，`init` 会自行 `mkfs` 并重建。

如果 init 没有自动格式化（例如 fstab 改坏了），退一步用：

```sh
adb shell 'umount /data; mke2fs -t ext4 -m 0 -O quota,project -L data /dev/block/by-name/userdata'
# 或主机侧
fastboot -w
fastboot format:ext4 userdata
```

### 5.3 验证

```sh
# Android
getprop ro.crypto.state        # 期望 unsupported（等价于未加密）
getprop sys.boot_completed     # 期望 1

# 在 Android 里写一个文件
adb shell 'echo hello > /sdcard/probe.txt'

# 进 TWRP 后读它
adb shell 'cat /data/media/0/probe.txt'    # 期望 hello
```

只有"Android 写的文件在 TWRP 里能读到"才算真的打通 —— 只看 `/sdcard` 能列目录不够。

> 首次启动可能耗时 1–3 分钟（init 在格式化 data），**期间不可断电**。

---

## 6. 事故记录：不要在 data 仍加密时先改 fstab

实验中出现过一次 bootloop：先改了 fstab 但没清 data，系统按"未加密"去挂一个加密的 `/data`，vold 失败 → init fatal → 反复重启；b 槽连续失败 7 次后被 ABL 判为 `unbootable`，进入彩灯模式。

恢复方法：`fastboot --set-active=a` 重置计数 → 用原始 vendor 镜像整盘回写复原 fstab → 正常启动。

**结论：fstab 改动与清 data 必须一次性连续完成，中间不能重启。**

---

## 7. 可逆性

想恢复加密：把原厂 vendor 镜像写回 `vendor_a`，再清一次 data，Android 首次启动会重新加密。

但要注意：一旦 data 处于未加密状态而 vendor 又要求加密，系统起不来；所以**写回原厂 vendor 与清 data 同样必须成对执行**。
