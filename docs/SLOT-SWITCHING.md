# 槽位机制：b 槽跑 TWRP、读 a 槽系统

> 本文解释三件事：为什么 TWRP 自带的"切槽"按钮不工作；`androidboot.slot_suffix=_a` 注入为什么能成立；以及为什么**不要**在 recovery 里改 GPT 属性位来切槽。

---

## 1. 设备的分区形态

- A/B 双槽 + `super` 动态分区，**无独立 recovery 分区**
- `super` 按槽切分：`system_a` 是 2.5 GB 的 super 本体，`system_b` 是 0 MB
- `boot_a` / `boot_b` 是唯一两个可引导槽位

所以把 TWRP 放进 `boot_b` 之后，TWRP 眼里自己是"b 槽的 recovery"，而 b 槽的 super 是空的 —— 系统分区全部挂不上。

---

## 2. 失败过的四条路

### 2.1 在 ramdisk 里塞 TWRP（失败）

MikuUI 的 boot.img 在 recovery 模式下 init 会把根切到**真实 system 分区**（pivoting 型）。因此在 ramdisk 的 `/system/` 下放的东西（替换 `system/bin/recovery`、加 `/twres`、改 `init.rc`）在 recovery 模式下**全部不可见**。

实测：进 recovery 后 `/system/bin/recovery` 是 ROM 原版 2,738,224 字节，`/twres` 不存在。

⇒ 结论：base 必须用**独立 ramdisk 的 TWRP 镜像**（TWRP 的 init 不 pivot）。

### 2.2 逐个重定向 by-name 链接（能用但不可取）

把 `/dev/block/by-name/system_b` 指向 `system_a` 对应的块设备，确实能让 mapper 出现全部逻辑分区并挂载。但它只覆盖 super 一条路径，且写死块设备号，分区表一变就失效。这是 T15/T16 的做法。

### 2.3 `setprop ro.boot.slot_suffix _a`（无效）

在 `init.recovery.qcom.rc` 的 `on early-init` 里 setprop → **被拒**，值仍是 `_b`。该属性在 cmdline 导入后即冻结。

### 2.4 改 boot header 的 cmdline（最终解法）

`/proc/cmdline` 的拼法是：

```
<boot 镜像 header 里的 cmdline>  +  <ABL 追加的 androidboot.*>
```

而 init 导入 `ro.boot.*` 时**先写先赢**（ro 属性一经写入即拒绝二次写入）。所以只要把

```
androidboot.slot_suffix=_a
```

放进 **header 的 cmdline**，它就排在 ABL 追加的 `_b` 之前，槽身份整体变成 a：super 解析、bootctl、`tw_active_slot` 全部跟随，**不再需要任何链接重定向**。

实测最终 cmdline 里两条并存：

```
androidboot.slot_suffix=_a    <-- header，生效
androidboot.slot_suffix=_b    <-- ABL 追加，被忽略
```

`getprop ro.boot.slot_suffix` → `_a`。

---

## 3. 为什么 TWRP 自带的切槽按钮永远空转

Reboot 页原来的 **Slot A** 按钮走 `setbootslot` 主题动作，实测必然无效。原因在 `TWPartitionManager::Set_Active_Slot()`：

```c
if (Active_Slot_Display == Slot) return;   /* 目标槽 == 自认槽 → 什么都不做 */
```

本镜像靠 header 注入让 TWRP 一启动就自认 A 槽，所以"切到 A"永远命中这行提前返回。该动作底层调 `boot-hal-1-0` 的 `IBootControl::setActiveBootSlot()`，无法从主题层绕过这个判断。

---

## 4. T24 的绕开方案（以及它为什么不该被使用）

`tools/build_slot_a_reboot.py` 的做法：

- 删除原 Slot A 按钮，Reboot 列表新增 **`Reboot Slot A From Recovery`**（用列表项而不是按钮，是因为原按钮半宽 + 54 px 字体放不下这条长文案）；
- 点按后执行 `recovery/root/system/bin/twrp-set-slot-a.sh`（副本见 `docs/twrp-set-slot-a.sh`，5,913 B，sha256 `5ec7349444a677cf17a96f213799304c24f7d101cdc34eb5fbe87c8c1f37fd3b`）。

脚本的做法（高通 ABL 的槽位状态存在 **GPT 属性位 bit48..63**，不在 misc）：

```
boot_a：set bit48,49,50,51,52,53（优先级 3 + active + 重试 7），clear bit54/55（successful / unbootable）
boot_b：clear bit50（active），其余属性保留，作为回退槽
另外：把 misc 偏移 864（bootloader_message_ab.slot_suffix）置 'a' 作为兜底
```

这等价于 `fastboot --set-active=a` 的语义（旧槽清 active、新槽置 0x3F）。脚本用 `sgdisk --attributes` 写、`sgdisk --info` 回读校验，日志落到 `/tmp/twrp-set-slot-a.log` 并复制一份到 `/cache`。

两个实现备注（踩过的坑）：

- TWRP 自带的 `sgdisk` 是精简构建，**只认长选项**（`--print` / `--info` / `--attributes`），`-p` / `-i` / `-A` 全部无效；
- 属性串要按第 3、4 位半字节判读（`d3` 的 `0x8` = unbootable，`d4` 的 `0x4` = active），按前缀判会误报。

### 4.1 实测结果：一次尝试，设备再没起来

T24 装进 b 槽后点了一次 `Reboot Slot A From Recovery`。重启即进入 **Sharp RGBW 四色循环**，此后：

- 无 Android、无 TWRP、无 adb；
- `fastboot --set-active=a`、重刷 `boot_a`/`boot_b` 无效；
- 用 EDL 直写已知可启动的 T22 到 `boot_a`，回读 md5 与源文件完全一致，**启动依旧 RGBW**；
- 后续全量回写所有分区（boot/dtbo/vbmeta/vendor/system/product/odm + 补丁 ABL）并逐项回读校验，全部与基准一致，**仍然无法引导**。

最终定位（离线反汇编 + 事故前后 `shbootlog` 交叉验证）：ABL 每次都能走到 `BootLinux start` → `get_property_pmicinfo`，**此后没有任何 level-3 日志**，然后以 PMIC `RESET_HARD`（PS_HOLD 硬复位）方式重新进入 ABL，`RESET_WATCHDOG` 出现 **0 次**；ABL 自身的 AVB 校验是 `VB2: boot state is: green`。

**归因结论（诚实版）**：脚本直接改 GPT 属性位这一动作**是否是**引导失效的直接原因，**无法证实**。可以证实的是：设备在脚本执行前能正常引导、执行后再也不能，且后续所有软件层回写都无法恢复。基于这个代价，本项目的最终建议是——

> **不要在 recovery 内改 GPT 属性位切槽。切槽只在 fastboot 里用 `fastboot --set-active=a|b`。**

### 4.2 `misc` 偏移 864 是无效兜底

脚本里那段把 `misc` 偏移 864 写成 `a` 的 `dd`，实测**根本没有落地**：事故后 misc 与事故前 1 MiB 基准 **0 字节差异**。原因也清楚——该偏移属于 AOSP `bootloader_message_ab` 的保留区，本机 ABL 走 GPT 属性位，不读它。

⇒ 任何"写 misc 切槽"的思路在这个平台上都没有意义。

---

## 5. 安全做法（推荐给后来者）

```sh
# 切到 b 槽（进 TWRP）
fastboot --set-active=b && fastboot reboot

# 切回 a 槽（进 Android）
fastboot --set-active=a && fastboot reboot

# 确认
fastboot getvar current-slot
fastboot getvar slot-successful:a
```

- 刷写 `boot_b` 会重置 `slot-retry-count`；只有**引导失败**才会让它递减 —— 判断"是否真的尝试过引导"要看递减，而不是看它不变。
- 若 b 槽连续失败被标 `unbootable`：`fastboot --set-active=a` 会重置计数并让设备回到能开机的槽。
