#!/usr/bin/env python3
"""生成 b 槽 TWRP 镜像（可复现的 T22 配方）。

用法：
    python3 build_slotb.py --base ../backup/T7-base.img --out ../payload/T22.img
    python3 build_slotb.py --base ../backup/boot_b.img --out /tmp/rebuild.img

核心改动只有一处：往 boot header 的 cmdline 追加
    androidboot.slot_suffix=_a
最终 /proc/cmdline = <header cmdline> + <ABL 追加的 androidboot.*>，
init 导入 ro.boot.* 时先写先赢，所以这一条盖过 ABL 追加的 _b，
TWRP 整体把设备认作 a 槽：super 解析、bootctl、tw_active_slot 全部跟随。

注意：--base 必须是"独立 ramdisk 的 TWRP 镜像"（不 pivot 的那种）。
MikuUI 的 boot.img 是 pivoting 型，拿它当 base 出来的镜像进 recovery
会切到真实 system，ramdisk 注入不可见。
"""
import argparse
import os
import sys

import repack as R

SLOT_ARG = 'androidboot.slot_suffix=_a'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--base', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--drop-slot', action='store_true',
                    help='去掉槽身份覆盖，回到物理槽语义')
    a = ap.parse_args()

    M = R.parse(a.base)
    entries = R.cpio_entries(M['ramdisk'])
    names = {e['name'] for e in entries}
    print('base: %s' % a.base)
    print('  cmdline 长度 %d, ramdisk 格式 %s, 条目 %d'
          % (len(M['cmdline']), M['fmt'], len(entries)))

    if 'init.recovery.qcom.rc' not in names:
        print('  [警告] 未找到 init.recovery.qcom.rc，base 可能不是 TWRP 独立 ramdisk')

    cmd = M['cmdline']
    parts = [p for p in cmd.split() if not p.startswith('androidboot.slot_suffix=')]
    if not a.drop_slot:
        parts.append(SLOT_ARG)
    h = dict(M)
    h['cmdline'] = ' '.join(parts)

    print('  cmdline: %d -> %d 字节' % (len(cmd), len(h['cmdline'])))
    if len(h['cmdline']) > 1536:
        sys.exit('cmdline 超过 header v1 的 1536 字节上限')

    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    R.build(h, a.out)
    R.cleanup(h)


if __name__ == '__main__':
    main()
