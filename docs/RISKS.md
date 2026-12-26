# 风险清单：这台机器上会毁掉设备的操作

> 全部条目都来自 2026-12-26 那次实测（一台真机，最后报废）。按"毁伤程度"排序。
> 凡是涉及"写分区"的动作，本节默认前提是：**先用 EDL 只读 dump 存好分区原样，并回读校验**。

---

## R1. 给 ABL 打补丁 → 设备彻底无法枚举

**这是最后一根稻草，完整记录如下。**

### 动机

引导失败时 ABL 的日志只在 `level 3` 才进 4 MiB 的 `shbootlog` ring buffer，而失败路径的打印全部走 `0x2d17c`（掩码 `0x80000000` / `0x400000` / `0x40`），级别不是 3。也就是说：**无论怎么 dump shbootlog，都看不到失败原因**。要看到，只能改代码放行打印。

### 做法

把 `abl.img` 解出的内层 PE32+（AArch64，778,440 B）中两条门控判断改成 NOP：

```
0x17964: cbz w17, 0x18214   ->  nop (0xD503201F)
0x17974: cbz w18, 0x18214   ->  nop (0xD503201F)
```

只放行"取 RAM partition 失败"这条打印，改动最小。镜像大小不变（1,048,576 B），解压后内层**只有这 8 字节不同**，外层因 LZMA 重压缩有 195,604 字节不同（压缩流重排，不是逻辑改动）。

### 实际执行

```
补丁件 sha256 : d30becaf49e683beff285ded707c1e4bb3cdd12d2f769038d7f79d88789b6861
写入前备份     : d92bfd746748071e78c6f3ca813a3b65e825dbbbe58f85ada1fd8f4b270c8c31
写入位置       : abl_a = LUN4 LBA 116746 ；abl_b = LUN4 LBA 117002（两槽都写）
回读结果       : 两槽均 = d30becaf…（写入确实落地）
```

### 结果

写入并 `EDL reset` 之后：

- 2 秒轮询采样 300 次（约 11 分钟）：手机相关 USB 枚举 **0 次**
- 50 ms 高频采样 16,736 次（约 14 分钟）：`CHANGE` 事件 **0 条**
- udev 持久监听：事件行 **0 条**
- 长按电源 20 s / 60 s + 音量上下 + 插线、音量上单键、插拔顺序反转、换端口/换线、纯电池：**全部无效**

主机侧**再未观察到任何 USB 电气/枚举活动**，连非预期 PID 都没有。

### 诚实结论

- **可以证实**：补丁只改内层 8 字节、写入已落地、写入后设备零枚举；并且在此之前设备已存在**独立的早期故障**（`BootLinux start` → `pmicinfo` → 无输出 → PMIC `RESET_HARD`，`RESET_WATCHDOG` 0 次，纯电池也一样瞬时复位）。
- **不能证实**：**补丁是不是"设备彻底失效"的直接原因。**
  原理上 ABL 位于 LUN4，PBL（Boot ROM）不读该分区；Sahara/EDL 属于 PBL 阶段，早于 XBL/ABL，所以"ABL 内容不影响 USB 枚举"是站得住的。但也**没有取得任何 XBL 阶段的日志或认证结果**，"PBL 没跑"与"PBL 跑了但 D+ 没上拉 / 在复位循环"这两种情形在主机侧无法区分。
- 也**不能证实**"XBL 拒载补丁版 ABL（哈希校验失败）"——那只是假设，没有任何观测支撑。

### 给后来者的建议

1. 不要为了"多打一行日志"去改 bootloader 层。收益是一行日志，风险是整机。
2. 如果非改不可：先确认 EDL 通道能在**设备此刻状态**下重复建立（不是"以前能"），并且**两槽都写**（只写一槽会造成槽间不一致）。
3. 改之前把原镜像、补丁件、回读件三份都留档并核对 sha256 —— 本仓库 `images/` 里保留了这三份，正是为了让这件事可复盘。

---

## R2. 在 recovery 内改 GPT 属性位切槽

**后果**：2026-12-26 09:00 左右执行后设备进入 RGBW 彩灯模式，最终报废（详见 [SLOT-SWITCHING.md](SLOT-SWITCHING.md) 第 4 节）。

**原因（机制层）**：`sgdisk --attributes` 是直接改写分区项里的 attribute 字段。写错位、写半截、或与 ABL 期望的解码不一致，都可能让 ABL 认为两个槽都不可引导。而且这一步没有任何回滚手段 —— `fastboot --set-active` 本身读的就是同一份属性位。

**规避**：切槽只用 `fastboot --set-active=a|b`。绝不在 recovery 内改 GPT。

---

## R3. 直接编辑 `/vendor/etc/fstab.qcom`（在 Android 或 TWRP 里）

**后果**：文件被截成 **0 字节**，系统无法开机。

**原因**：vendor 分区 **705M/705M 满盘**，仅 552 空闲块、9 个空闲 inode。`sed -i` 先截断再写，`cp` 需要同时存在新旧两份 —— 都会 ENOSPC，然后把目标文件毁掉。另外 `adb remount` 的改动只落在 overlay（upperdir 在 `/mnt/scratch`），重启即失效，容易误判"已生效"。

**规避**：离线用 `debugfs` 改镜像 + 整盘 raw 回写，见 [FBE-DISABLE.md](FBE-DISABLE.md)。

---

## R4. 在 data 仍加密时先改 fstab（或改完不马上清 data）

**后果**：vold 挂载失败 → `init` fatal → 无限重启 → b 槽连续失败 7 次被标 `unbootable` → 彩灯模式。

**原因**：fstab 说"未加密"，data 实际是加密的，`fs_mgr` 既不满足加密挂载也不满足未加密挂载。

**规避**：改 fstab 与清 data **必须在同一次会话内连续完成**，中间不能重启。已出事就用原始 vendor 镜像整盘回写复原 + `fastboot --set-active=a` 重置计数。

---

## R5. 未解除 FRP 就清 data

**后果**：开机卡在"输入上一次的图案/密码"，无解。

**原因**：FRP 凭据不在 `/data`，而在 `frp` 分区的 persistent data block，离线校验，清 data 不会清除。

**规避**：先在能开机的系统里移除账号并重启确认不再验证。本仓库不提供任何绕过手段。

---

## R6. 相信 `fastboot flash` 的 OKAY

**后果**：以为刷进去了，实际分区内容没变。

**实测**：本轮排查出现过 `Writing 'odm' OKAY` 但 **a/b 两槽都没被替换**的情况；也出现过"写了但落点不符"。

**规避**：一切写分区都走 EDL（绝对偏移 / 分区名），写完立即回读并比对 sha256。`fastboot flash` 只用于"刷完立刻 `fastboot getvar` 能自证"的简单场景。

---

## R7. 用 `fastboot boot` 做免刷机测试

**后果**：任何镜像都失败，浪费大量时间误判"镜像坏了"。

**实测**：

```
fastboot boot <任意 boot 镜像>
Sending 'boot.img' ... OKAY            <- 传输没问题
Booting ... FAILED (remote: 'Failed to load/authenticate boot image: Device Error')
```

**原因**：`EFI_DEVICE_ERROR(7)` 在 ABL 全 `.text` 内**合成 0 次**，是下层（UFS BlockIo / SCM/TZ）返回值的透传；`CmdBoot` 的 5 道格式/尺寸门槛各有独立错误串，观测到的是第 6 道，说明镜像本身没问题。4 MiB `shbootlog` 全量（1185 段）中也**没有任何一次成功的 `fastboot boot` 记录**，这条路径在该 ABL 上很可能是先天性不可用。官方签名镜像也一样失败。

**规避**：测试 TWRP 就 `flash boot_b` + `set-active=b`。

---

## R8. `setprop ctl.restart recovery`

**后果**：USB gadget 无法重建，设备从总线消失，只能强制断电重启。

**规避**：不要在 TWRP 里重启 recovery 服务。

---

## R9. `sgdisk` 用短选项

**后果**：命令静默失败或报参数错误，脚本误以为写入成功。

**原因**：TWRP 自带的 `sgdisk` 是精简构建，只认长选项（`--print` / `--info` / `--attributes`）。

**规避**：只用长选项，并在写完后用 `--info` 回读校验。

---

## R10. 写 `misc` 偏移 864 当槽位兜底

**后果**：完全无效（不会坏，但也不会生效）。

**实测**：事故后 `misc` 与事故前 1 MiB 基准 **0 字节差异** —— 那段 `dd` 根本没落地。该偏移属 AOSP `bootloader_message_ab` 的保留区，本机 ABL 读 GPT 属性位，不看它。

**规避**：不要用这个思路切槽。

---

## R11. 用 MikuUI 的 boot.img 当 TWRP base

**后果**：进 recovery 后根被切到真实 system，ramdisk 里注入的东西全部不可见，白忙。

**规避**：base 必须是"独立 ramdisk 的 TWRP 镜像"（不 pivot）。见 [SLOT-SWITCHING.md](SLOT-SWITCHING.md) 第 2.1 节。

---

## R12. 把本镜像当"往 b 槽刷系统"的环境

**后果**：直接毁掉 a 槽的 Android。

**原因**：镜像通过 header 注入让 TWRP 认为自己在 a 槽，所以它挂载、读写的都是 **`super_a` 里的真实系统**。这是设计目的（能备份 a 槽），但也意味着任何"给 b 槽刷东西"的操作实际打在 a 槽上。

**规避**：把它当"a 槽的维护环境"，写操作前先确认目标分区名。

---

## 一页速查

| 动作 | 会不会炸 |
|---|---|
| `fastboot flash boot_b` + `--set-active=b` | 安全（刷前备份 `boot_a`） |
| `fastboot --set-active=a` | 安全，也是唯一的救援手段之一 |
| 在 recovery 里用 TWRP 备份/浏览 a 槽分区 | 安全（只读） |
| 离线改 vendor 镜像 + raw 回写 + 立刻清 data | 可控，但顺序必须一次做对（R3/R4） |
| 清 data（已解除 FRP） | 会丢数据，不炸机 |
| 清 data（未解除 FRP） | 卡验证，无法自救 |
| 在 recovery 内改 GPT 属性位切槽 | **本机报废起点**（R2） |
| 改 ABL 再刷两槽 | **最后一次改动，之后零枚举**（R1） |
| `fastboot boot` 测试 | 必定失败，浪费时间（R7） |
