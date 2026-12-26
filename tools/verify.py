#!/usr/bin/env python3
"""镜像校验：确认一个 boot.img 是否具备"b 槽 TWRP + a 槽身份"特征。

用法： python3 verify.py ../backup/boot_b.img
"""
import sys

import repack as R

MUST_HAVE = ['init', 'init.recovery.qcom.rc', 'system/bin/recovery',
             'twres/ui.xml', 'twres/portrait.xml']
NICE_TO_HAVE = ['sbin/recovery', 'system/bin/sh', 'twres/languages/en.xml']


def main():
    img = sys.argv[1] if len(sys.argv) > 1 else '../backup/boot_b.img'
    M = R.parse(img)
    es = R.cpio_entries(M['ramdisk'])
    names = {e['name'] for e in es}
    cmd = M['cmdline']

    print('镜像: %s' % img)
    print('  ramdisk 格式: %s, 条目: %d' % (M['fmt'], len(es)))
    print('  槽身份: %s' % ('=_a（逻辑槽 A）' if 'androidboot.slot_suffix=_a' in cmd
                          else '未覆盖（跟随物理槽）'))
    print('  super_partition: %s'
          % ('system' if 'androidboot.super_partition=system' in cmd else '?'))

    ok = True
    for n in MUST_HAVE:
        hit = n in names
        print('  [%s] %s' % ('OK' if hit else '缺失', n))
        ok &= hit
    for n in NICE_TO_HAVE:
        print('  [%s] %s' % ('OK' if n in names else '--', n))

    if 'init.recovery.qcom.rc' in names:
        rc = next(e for e in es if e['name'] == 'init.recovery.qcom.rc')
        txt = rc['data'].decode('utf-8', 'replace')
        for probe in ('setprop ro.boot.slot_suffix',
                      'symlink /dev/block/sde34 /dev/block/by-name/system_b'):
            if probe in txt:
                print('  [残留] rc 里有已废弃的写法: %s' % probe)

    print('\n结论: %s' % ('可刷入 b 槽使用' if ok else '缺少关键文件，不可用'))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
