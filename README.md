# TWRP for Sharp AQUOS R2 compact (803SH / Pucci)

给 **Sharp AQUOS R2 compact 803SH**（codename `Pucci` / `SG803SH`，Qualcomm SDM845）用的 TWRP 移植成果。

- TWRP 版本：**3.7.0_11-0**
- 移植来源：**OnePlus 6（`enchilada`）官方 TWRP 3.7.0_11-0**（Android 11 / sdk30 分支）的独立 ramdisk 与 recovery 二进制，配本机 kernel / dtbo 重新打包
- 运行系统：MikuUI 17（Android 12 基底），bootloader 已解锁
- 实测可用能力：进入 TWRP、触摸与显示正常、可挂载并读写 **a 槽**的 super 动态分区、可在 b 槽运行而完全不动 a 槽

> ## ⚠️ 项目状态：设备已报废，仓库为存档
>
> 测试机在 **2026-12-26** 的一次"在 recovery 内切换启动槽"实验中进入 Sharp RGBW 彩灯模式，此后所有回写（EDL 逐分区写入并回读校验全部一致）都无法恢复引导，最终连 USB 枚举都消失，判定不可维修。
>
> 因此本仓库的所有内容都是**事故前实测可用**的成果与原样记录，**没有在最终状态下再验证过**。文中所有"实测"标注均指 2026-12-26 09:00 之前的测试机行为。请把这里当成"一位后来者的完整笔记"，而不是在被支持的产品。
>
> 最危险的那一步与它的完整经过见 [docs/RISKS.md](docs/RISKS.md)。

---

## 1. 这个设备为什么特殊

803SH 是 **recovery-as-boot** 设备，**没有独立 recovery 分区**：

```sh
$ fastboot getvar has-slot:recovery
FAILED (remote: 'GetVar Variable Not found')
```

只有 `boot_a` / `boot_b` 两个可引导槽位，ABL 的加载目标在编译期固定，**在 GPT 里新增一个 `recovery` 分区不会被读取**。

所以"系统能正常开机"与"能进 TWRP"天然互斥。本方案的选择是：

```
a 槽 = 正常 Android（全程不动）
b 槽 = TWRP（boot 镜像形态）
```

并在 TWRP 的 boot header 里注入 `androidboot.slot_suffix=_a`，让 b 槽里的 TWRP **逻辑上以 a 槽身份运行**，从而能正确解析 `super_a`、挂载真实系统分区。细节见 [docs/SLOT-SWITCHING.md](docs/SLOT-SWITCHING.md)。

---

## 2. 镜像清单

| 文件 | 大小 (B) | sha256 | 说明 |
|---|---|---|---|
| `images/twrp/T22-rebuild.img` | 45,293,568 | `684310b4f6edaf377f2ca8f01f4d4cec4760b706138d6443ae1c55775fbf0f2d` | **推荐使用**。data 解密流程跑通时的干净快照，b 槽 TWRP + a 槽身份 |
| `images/twrp/T23-hint.img` | 45,293,568 | `d4e29e8b69c7b878808fc48fa459bb7375bb39998adf7eb9e3776f44ac3cc2cb` | T22 + 主页槽位提示（`tools/add_hint.py`），仅离线校验过 XML 良构，**未上机** |
| `images/twrp/T24-slot-a.img` | 45,293,568 | `09123071fe020a77dc098ebbfd53e6fd6446e3ffb5afe12c0b6f3267bb3d03f5` | **事故载体**，仅供溯源。新增 `Reboot Slot A From Recovery`，见第 6 节 —— 不要刷 |
| `images/boot/boot_a.img` | 67,108,864 | `42c39e83ef108917ec66d1d9403ef350d6bbc0c106c3a72da58c2cb67d459f3a` | 原厂 MikuUI boot（a 槽），与官方 `boot.img` 逐字节相同 |
| `images/boot/boot_b.img` | 67,108,864 | `7ab9a781d3ee606ee099ca0c803f115ca13616b63d9e2cce9c58d76f8c56830c` | 原厂 MikuUI boot（b 槽），用于把 b 槽还原成 Android |
| `images/boot/dtbo_a.img` / `dtbo_b.img` | 8,388,608 | `3d3a80234be93363e0bca7adb2cb29d1b78a0a652171a201bb696e4de3a8419e` | 原厂 dtbo，两槽相同 |
| `images/boot/vbmeta_a.img` / `vbmeta_b.img` | 65,536 | `f6d6da50c42bd1fc5a591749698342cae533b29e5408fec9eac8cb7012461835` | 原厂 vbmeta，两槽相同；`flags = 0x3`（verification + hashtree 均关闭） |

TWRP 镜像本身就是 **boot 格式**（recovery-as-boot），直接 `fastboot flash boot_b` 使用，不需要额外转换。

> **关于体积**：仓库约 315 MB，最大单文件 67 MB，全部低于 GitHub 100 MB 单文件上限，因此**未使用 Git LFS**（也不需要额外安装）。之所以把原厂 boot/dtbo/vbmeta 一并入库，是因为这台机器已报废、MikuUI 17 的 OTA 也非公开渠道可长期获取，这些文件在别处已经没有可靠副本。

---

## 3. 安装（b 槽法，a 槽不动）

前置：bootloader 已解锁、能进 fastboot、**已备份 `boot_a` 与 `boot_b`**。

```sh
# 1) 校验镜像
sha256sum images/twrp/T22-rebuild.img
# 期望 684310b4f6edaf377f2ca8f01f4d4cec4760b706138d6443ae1c55775fbf0f2d

# 2) 只写 b 槽，a 槽一个字节都不碰
fastboot flash boot_b images/twrp/T22-rebuild.img

# 3) 切到 b 槽
fastboot --set-active=b

# 4) 重启进 TWRP
fastboot reboot
```

**必须回读校验**（`fastboot flash` 在本机出现过"打印 OKAY 但内容没变"的假成功，见 [docs/RISKS.md](docs/RISKS.md)）：

```sh
fastboot getvar current-slot          # 期望 b
fastboot getvar slot-successful:b     # 进过一次 TWRP 后应为 yes
```

TWRP 内可用 `dd if=/dev/block/by-name/boot_b bs=1M count=45 | sha256sum` 复核前 45,293,568 字节。

---

## 4. 进入 / 退出

| 目标 | 操作 |
|---|---|
| 进 TWRP | `fastboot --set-active=b` → `fastboot reboot` |
| 回 Android | `fastboot --set-active=a` → `fastboot reboot` |
| 在 TWRP 里备份 a 槽系统 | 直接可用：TWRP 挂载、读写的都是 `super_a` 的真实分区 |

**界面显示 `Current Slot: A` 是设计使然**：逻辑槽 = a，物理槽 = b。看到 A 不代表系统装在 a 槽被替换了。

> 不要在本机上依赖 `fastboot boot <img>`：该 ABL 的 RAM 启动路径对任何镜像（含官方签名）都返回 `Failed to load/authenticate boot image: Device Error`，见 [docs/RISKS.md](docs/RISKS.md)。

---

## 5. 让 `/data` 可读（FBE 强制关闭）

进 TWRP 后 `/sdcard` 是乱码、`/data` 挂不上 —— 原因是 recovery 环境里 TEE keymaster 服务起不来，FBE 密钥拿不到（完整排查见 [docs/FBE-DISABLE.md](docs/FBE-DISABLE.md)）。

真正可行的解法是**在 vendor 里关掉 FBE**，然后清一次 data 让 init 自己格式化。核心顺序（顺序错一步就前功尽弃）：

```
① 解除 FRP（在正常 Android 里移除账号并重启确认）
② 离线修改原厂 vendor 镜像里的 /etc/fstab.qcom（去掉 fileencryption=）
③ raw 回写整个 vendor 分区
④ 同一次会话内清掉 userdata 头部 64 MiB，让 init 的 formattable 分支自己 mkfs
⑤ 启动 Android，验证 ro.crypto.state=unsupported
⑥ 进 TWRP，验证能读到 Android 写入的文件
```

完整命令、验证方法与"为什么必须用原厂 fstab"见 **[docs/FBE-DISABLE.md](docs/FBE-DISABLE.md)**。

---

## 6. 槽位切换：为什么最后建议你不要用

TWRP Reboot 页里原本的 **Slot A** 按钮（`setbootslot` 主题动作）在本机上**必然空转**，原因是 `TWPartitionManager::Set_Active_Slot()` 里：

```c
if (Active_Slot_Display == Slot) return;   /* 目标槽 == 自认槽 → 什么都不做 */
```

本镜像靠 header 注入让 TWRP 自认 a 槽，所以"切到 A"永远命中这行提前返回。

为绕开它，`tools/build_slot_a_reboot.py` 生成了 T24：换成列表项 `Reboot Slot A From Recovery`，点击执行 `docs/twrp-set-slot-a.sh`，用 TWRP 自带 `sgdisk` 直接改 **GPT 分区属性位**（bit48-53 优先级/active/重试），并把 `misc` 偏移 864 的 `slot_suffix` 置 `a` 兜底。

**T24 从未完成过一次可用验证**：装上去点了一次，设备随即进入彩灯模式并最终报废（归因未证实，但时间上紧接该脚本执行）。因此：

- 切槽请一律用 `fastboot --set-active=a` / `=b`；
- **不要在 recovery 内改 GPT 属性位来切槽**；
- T24 只作为事故溯源样本保留，不要刷。

机制细节、写入属性位的等价关系、以及那次事故的完整记录见 [docs/SLOT-SWITCHING.md](docs/SLOT-SWITCHING.md)。

---

## 7. 风险速查表

完整说明（现象 / 原因 / 规避）见 **[docs/RISKS.md](docs/RISKS.md)**。

| 危险动作 | 后果 |
|---|---|
| 在 Android/TWRP 里直接编辑 `/vendor/etc/fstab.qcom` | vendor 分区 100% 满，`sed -i`/`cp` 报 ENOSPC 并**把文件截成 0 字节** → 无法开机 |
| 先改 fstab 再清 data（或只做一半） | data 仍加密但 fstab 说未加密 → vold 失败 → init fatal → 反复重启 → 槽被判 unbootable → 彩灯 |
| 清 data 前未解除 FRP | 开机卡在"输入上一次的图案"，且没有绕过手段 |
| 用脚本改 GPT 属性位切槽 | 本机唯一一次设备报废就发生在这一步之后 |
| 手写 `misc` 偏移 864 做槽位兜底 | ABL 不读该字段，**完全无效**（我们的脚本里那段 `dd` 也没落地） |
| 相信 `fastboot flash` 的 OKAY | 出现过"两槽都没被替换"的假成功；恢复一律 EDL 写入 + 回读校验 |
| `fastboot boot` 做免刷机测试 | 该 ABL 上恒定失败，与镜像无关 |
| `setprop ctl.restart recovery` | USB gadget 无法重建，设备从总线消失，只能强制断电 |
| 给 ABL 打日志掩码补丁 | 本机最后一次改动，之后设备再未枚举（因果未证实，但**不要重复**） |

---

## 8. 源码与构建

```
Android.bp / Android.mk / AndroidProducts.mk / BoardConfig.mk / device.mk / system.prop
twrp_Pucci.mk                 PRODUCT_MODEL := Sharp R2 Compact 803SH
gpt-utils/                    TWRP 的 GPT 工具（属性位读写）
prebuilt/                     本机 kernel（Image.gz-dtb / Image.gz-dtb-4.19）与 stock 4.9 模块
recovery/root/                init.recovery.qcom.rc、recovery.fstab、vendor 侧 keymaster/qseecomd 库
recovery/root/system/bin/twrp-set-slot-a.sh   切槽脚本（事故载体，见第 6 节）
tools/                        repack.py / build_slotb.py / add_hint.py / build_slot_a_reboot.py / verify.py
images/                       成品镜像（见第 2 节）
docs/                         FBE、槽位、风险三份详解 + 事故相关源码副本
```

构建脚本怎么用：

```sh
cd tools
python3 build_slotb.py --base <一份"独立 ramdisk"的 TWRP boot.img> --out twrp-slotb.img
python3 verify.py twrp-slotb.img          # 校验 b 槽特征 + cmdline 槽身份
```

- `repack.py` —— 拆包/重打包核心。用 `unpack_bootimg --format=mkbootimg` 取参数，不手写 header 结构体；ramdisk 压缩格式自动识别（gzip/lz4/zstd）；cpio 按 newc 规范自行解析重建。
- `build_slotb.py` —— 生成 b 槽镜像，核心改动只有 cmdline 里那一条 `androidboot.slot_suffix=_a`。
- `add_hint.py` —— 给主页（`main2`）插入槽位提示，只改主题 XML，改完做 XML 良构校验（主题一旦不良构，TWRP 会静默回退内置主题）。
- `build_slot_a_reboot.py` —— 纠正 `ro.product.model`（`default.prop` / `prop.default` 两处）并把 Reboot 页 Slot A 按钮替换成 `Reboot Slot A From Recovery`；**该脚本的产出就是 T24，未验证成功**。
- `verify.py` —— 校验镜像是否具备"b 槽 TWRP + a 槽身份"特征。

> **base 必须选"独立 ramdisk 的 TWRP 镜像"**。用 MikuUI 的 boot.img 当 base 出来的镜像进 recovery 会把根切到真实 system 分区，ramdisk 里注入的一切（`/system/bin/recovery`、`/twres`、`init.rc`）全部不可见 —— 这是本项目最早反复失败的根本原因。

---

## 9. 已验证 / 未验证

**已验证（事故前，实测）**

- T22 能进入 TWRP，触摸、显示正常
- 能挂载并读写 a 槽的 super 动态分区（system/vendor/product/odm）
- `getprop ro.boot.slot_suffix` 返回 `_a`，且 `/proc/cmdline` 中 header 注入值排在 ABL 追加值之前生效
- 关闭 FBE 后 `ro.crypto.state=unsupported`，Android 与 TWRP 双向读写 `/sdcard` 正常
- `fastboot --set-active=a/b` 可正常切换

**未验证 / 未完成**

- T23 的主页提示、T24 的切槽按钮：均只做过离线校验，**未成功上机**
- recovery 内直解 FBE：结论是当前基底做不到（TEE keymaster 起不来），未找到可行补丁
- 通话/相机等 Android 侧功能与本仓库无关，未涉及

---

## 10. 致谢 / Credits

只列 GitHub ID 与主页，不臆造姓名。

### 解锁 Bootloader

- [Ruyue-Kinsenka](https://github.com/Ruyue-Kinsenka) —— Unlockable ABL。本机刷入的 `abl-unlock.img` 出自其仓库的 `assets/`。
- [hsh114514](https://github.com/hsh114514) —— GhostLock（CVE-2026-43499）的 4.9 内核适配。属于解锁链的前置环节：拿不到临时 root 就写不了 `shdiag` 标记，进不了 EDL。

### 工具与上游项目

- [Daniel224455 / Daniel Grobert](https://github.com/Daniel224455) —— Katana（CVE-2021-30327 的 SDM845 实现）与 sdm845-payloads。真名出自 `katana.py` 的 SPDX 版权头。
- [bkerler](https://github.com/bkerler) —— `edl`，Firehose 客户端；本项目的 EDL 读写全部由它执行。
- [transaero21](https://gist.github.com/transaero21/2c36a23a6d845a0af90d958070b43a19) —— OTA 列表，解锁前定位最新固件用的数据源。
- [Team Win Recovery Project](https://github.com/TeamWin) —— TWRP 本体。
- OnePlus 6（`enchilada`）官方 TWRP 3.7.0_11-0 —— 本镜像的 ramdisk 与 recovery 二进制基底。

### 其它

- DeepSeek V4.1 Flash —— 解锁流程文档与部分移植文档的撰写辅助（LLM，非开发者）。

### 出处与更正

以上署名取自 TM1607 上 `sharp-pucci-unlock-master/README.md` 的 `## Credits`（2026-12-20 07:25:37 +0800，5,923 B，sha256 `88f81f34…`）。除 Daniel Grobert 外均只有 GitHub ID，未附真实姓名，也未找到论坛 / Telegram 的原始发布帖。署名有误或需要补充请开 issue。

---

## 11. 结语

这份移植的核心结论其实只有三条：

1. **b 槽跑 TWRP、a 槽跑系统**，靠 boot header 注入槽身份来实现"跨槽读系统"，不需要改分区表、不需要符号链接重定向。
2. **FBE 在 recovery 里解不开**，能落地的方案是关掉 ROM 侧 FBE 再清一次 data；改 fstab 必须离线改镜像并整盘回写，因为 vendor 是满盘。
3. **切槽只在 fastboot 里做**。任何在 recovery 内改 GPT 属性位、改 misc、写 slot 状态的尝试，收益为零、风险极高 —— 本项目就是在一个设备上把这条路的代价付完了。

如果这台机器还在你手上：先备份 `boot_a`，再动 b 槽。
