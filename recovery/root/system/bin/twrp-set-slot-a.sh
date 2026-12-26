#!/system/bin/sh
# 把下次启动槽切到 A，等价于主机侧 `fastboot --set-active=a`。
#
# 为什么不用 TWRP 的 setbootslot 动作：
#   TWRP 3.7 的 TWPartitionManager::Set_Active_Slot() 在"目标槽 == 当前槽"时直接 return
#   （partitionmanager.cpp: if (Active_Slot_Display == Slot) return;）。
#   本镜像靠 boot header 注入 androidboot.slot_suffix=_a，TWRP 一启动就自认在 A 槽，
#   所以主题里原有的 Slot A 按钮永远空转。这里绕开该动作，按高通的存储位置直接写。
#
# 高通 ABL 不把槽位状态放在 misc，而是存在 GPT 分区属性字段的 bit48..63（AB 属性区），
# 布局（见 gpt-utils/gpt-utils.h 与 lk 的 ab_partition_parser）：
#   bit48-49  优先级（3）
#   bit50     active
#   bit51-53  剩余重试次数（7）
#   bit54     boot successful
#   bit55     unbootable
# fastboot --set-active=a 的等价写入：
#   boot_a -> 优先级 3 + active + 重试 7，清 successful / unbootable（即属性 0x3F）
#   boot_b -> 只清 active 位，其余属性保留，作为失败回退槽
# 只改属性、不改分区表，因此不动分区布局也不影响正在使用的分区。

set -u

LOG=/tmp/twrp-set-slot-a.log
BYNAME=${TWRP_BYNAME:-/dev/block/bootdevice/by-name}
SGDISK=${TWRP_SGDISK:-sgdisk}

[ -d "$BYNAME" ] || BYNAME=/dev/block/by-name

log() {
	echo "$*"
	echo "$*" >> "$LOG" 2>/dev/null
}

# /dev/block/sde28 -> /dev/block/sde ；/dev/block/mmcblk0p12 -> /dev/block/mmcblk0
disk_of() {
	_dev=$(readlink -f "$1" 2>/dev/null) || return 1
	[ -n "$_dev" ] || return 1
	case "$_dev" in
	*p[0-9]*) echo "${_dev%p*}" ;;
	*) echo "${_dev%%[0-9]*}" ;;
	esac
}

# 用 sgdisk -p 的列表按名字取分区号；失败再逐项 -i 扫描兜底
part_num() {
	_disk=$1
	_name=$2
	_num=$("$SGDISK" --print "$_disk" 2>/dev/null | awk -v n="$_name" '$NF == n { print $1; exit }')
	if [ -n "${_num:-}" ]; then
		echo "$_num"
		return 0
	fi
	_cnt=$("$SGDISK" --print "$_disk" 2>/dev/null | awk '$1 ~ /^[0-9]+$/ { c++ } END { print c + 0 }')
	_i=1
	while [ "$_i" -le "${_cnt:-0}" ]; do
		if "$SGDISK" --info "$_i" "$_disk" 2>/dev/null | grep -q "Partition name: '$_name'"; then
			echo "$_i"
			return 0
		fi
		_i=$((_i + 1))
	done
	return 1
}

part_flags() {
	"$SGDISK" --info "$2" "$1" 2>/dev/null | sed -n 's/^Attribute flags: *//p'
}

attrib() {
	# attrib <disk> <partnum> <set|clear> <bit>
	# 注意：TWRP 自带的 sgdisk 是精简构建，只认长选项（-A/-i/-p 均无效）
	"$SGDISK" --attributes "$2:$3:$4" "$1" >/dev/null 2>>"$LOG" || return 1
}

BOOT_A="$BYNAME/boot_a"
BOOT_B="$BYNAME/boot_b"
[ -e "$BOOT_A" ] || { log "错误: 找不到 $BOOT_A"; exit 1; }
[ -e "$BOOT_B" ] || { log "错误: 找不到 $BOOT_B"; exit 1; }

DISK_A=$(disk_of "$BOOT_A") || { log "错误: 无法解析 $BOOT_A 所在磁盘"; exit 1; }
DISK_B=$(disk_of "$BOOT_B") || { log "错误: 无法解析 $BOOT_B 所在磁盘"; exit 1; }
NUM_A=$(part_num "$DISK_A" boot_a) || { log "错误: 在 $DISK_A 上找不到 boot_a 的 GPT 项"; exit 1; }
NUM_B=$(part_num "$DISK_B" boot_b) || { log "错误: 在 $DISK_B 上找不到 boot_b 的 GPT 项"; exit 1; }

log "boot_a: $BOOT_A -> $DISK_A #$NUM_A"
log "boot_b: $BOOT_B -> $DISK_B #$NUM_B"
log "写入前属性: boot_a=$(part_flags "$DISK_A" "$NUM_A") boot_b=$(part_flags "$DISK_B" "$NUM_B")"

# A 槽：优先级(48,49) + active(50) + 重试 7(51,52,53)，清 successful(54)/unbootable(55)
for _bit in 48 49 50 51 52 53; do
	attrib "$DISK_A" "$NUM_A" set "$_bit" || { log "错误: 设置 boot_a 属性位 $_bit 失败"; exit 1; }
done
attrib "$DISK_A" "$NUM_A" clear 54 || { log "错误: 清除 boot_a successful 位失败"; exit 1; }
attrib "$DISK_A" "$NUM_A" clear 55 || { log "错误: 清除 boot_a unbootable 位失败"; exit 1; }

# B 槽：只清 active，保留优先级/重试/successful，便于回退
attrib "$DISK_B" "$NUM_B" clear 50 || { log "错误: 清除 boot_b active 位失败"; exit 1; }

# 兼容兜底：把 misc 里 bootloader_message_ab.slot_suffix（偏移 864，32 字节）也置为 "a"。
# 本机 ABL 走 GPT 属性时该字段不被读取，写入无副作用；若引导链路改读 misc 也能生效。
MISC="$BYNAME/misc"
if [ -e "$MISC" ]; then
	if dd if=/dev/zero of="$MISC" bs=1 seek=864 count=32 conv=notrunc 2>>"$LOG" \
		&& printf 'a' | dd of="$MISC" bs=1 seek=864 conv=notrunc 2>>"$LOG"; then
		log "misc.slot_suffix 已置为 a（偏移 864）"
	else
		log "提示: misc.slot_suffix 写入失败，已忽略（不影响 GPT 方案）"
	fi
fi

FA=$(part_flags "$DISK_A" "$NUM_A")
FB=$(part_flags "$DISK_B" "$NUM_B")
log "写入后属性: boot_a=$FA boot_b=$FB"

sync

# 校验：属性串形如 1072000000000000（16 位十六进制，高位在前）
#   d1 = bit63-60（bit60 是其它用途标志，本脚本不动它，所以前缀不一定是 003F）
#   d3 = bit55-52（d3 的 0x8 位 = unbootable）
#   d4 = bit51-48（d4 的 0x4 位 = active）
case "$FA" in
????????????????) ;;
*)
	log "错误: boot_a 属性串格式异常 '$FA'"
	exit 1
	;;
esac
A3=$(echo "$FA" | cut -c3)
A4=$(echo "$FA" | cut -c4)
B4=$(echo "$FB" | cut -c4)
case "$A3" in
[0-7]) ;;
*)
	log "错误: boot_a 的 unbootable 位未清（属性 '$FA'）"
	exit 1
	;;
esac
case "$A4" in
4|5|6|7|C|D|E|F) ;;
*)
	log "错误: boot_a 的 active 位未置上（属性 '$FA'）"
	exit 1
	;;
esac
case "$B4" in
0|1|2|3|8|9|A|B) ;;
*)
	log "错误: boot_b 的 active 位未清掉（属性 '$FB'）"
	exit 1
	;;
esac

log "完成: 下次启动槽已设为 A（等价的 fastboot --set-active=a）"

# /tmp 在重启后即消失，把日志副本落到 /cache，方便重启进 Android 后回查
if [ -d /cache ]; then
	cp "$LOG" /cache/twrp-set-slot-a.log 2>/dev/null \
		&& echo "日志副本: /cache/twrp-set-slot-a.log" >> "$LOG" 2>/dev/null
fi

# 留几秒给用户看屏上的写入前后属性，然后由主题动作 reboot system 重启
sleep 5

exit 0
