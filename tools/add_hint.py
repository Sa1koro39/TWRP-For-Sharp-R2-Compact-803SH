#!/usr/bin/env python3
"""给主页加槽位提示（只改主题 XML，不碰二进制）。

TWRP 的主题 main 页其实只做一次重定向到 main2，所以真正要改的是 main2。
布局实测：row4_header_y=168（版本号，font_m 42）、row2a_y=352（首个按钮），
中间 y=210..352 是空档，容得下两行文字，不会压到按钮。

用法：
    python3 add_hint.py --base ../backup/boot_b.img --out ../payload/T23-hint.img
"""
import argparse
import os
import sys

import repack as R

ANCHOR = '''			<text style="text_m">
				<condition var1="tw_no_cpu_temp" var2="0"/>
				<placement x="%col1_x_header%" y="%row4_header_y%"/>
				<text>%tw_version%</text>
			</text>'''

HINT = ANCHOR + '''

			<text style="text_m">
				<placement x="%col1_x_header%" y="232"/>
				<text>B 槽 TWRP · System 来自 A 槽</text>
			</text>

			<text style="text_s">
				<placement x="%col1_x_header%" y="286"/>
				<text>写入即改 A 槽真实系统 · 回系统: Reboot &gt; Set Boot Slot A</text>
			</text>'''


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--base', required=True)
    ap.add_argument('--out', required=True)
    a = ap.parse_args()

    M = R.parse(a.base)
    entries = R.cpio_entries(M['ramdisk'])
    by = {e['name']: e for e in entries}

    t = by.get('twres/portrait.xml')
    if t is None:
        sys.exit('未找到 twres/portrait.xml，主题结构不符')

    s = t['data'].decode('utf-8')
    if ANCHOR not in s:
        sys.exit('锚点未找到（版本号那一行结构变了），需重新定位插入点')
    if 'B 槽 TWRP' in s:
        sys.exit('提示已存在，无需重复插入')

    s2 = s.replace(ANCHOR, HINT, 1)
    # 主题 XML 必须保持良构，否则 TWRP 会回退到内置主题
    import xml.etree.ElementTree as ET
    ET.fromstring(s2)

    t['data'] = s2.encode()
    h = dict(M)
    h['ramdisk'] = R.cpio_build(entries)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    R.build(h, a.out)
    print('已插入主页提示 +%d 字节，XML 校验通过' % (len(s2) - len(s)))
    R.cleanup(h)


if __name__ == '__main__':
    main()
