#!/usr/bin/env python3
"""在 b 槽 TWRP 镜像上做两处改动并重打包。

改动 1：型号串纠正
    ramdisk 的 default.prop / prop.default 里都是
        ro.product.model=Sharp R2C Compact 803SH
    多了一个 C，统一改成
        ro.product.model=Sharp R2 Compact 803SH
    设备树侧的同源定义是 twrp_Pucci.mk 的 PRODUCT_MODEL（已同步修改），
    本脚本负责把已经烤进 ramdisk 的属性改对。

改动 2：Reboot 页的切 A 槽入口
    原来的 Slot A 按钮走 TWRP 的 setbootslot 动作。TWRP 3.7 在
    "目标槽 == 当前槽"时直接 return，而本镜像靠 cmdline 注入
    androidboot.slot_suffix=_a，TWRP 自认已在 A 槽，所以那个按钮永远空转。
    这里删掉该按钮，改为 Reboot 列表里的一项「Reboot Slot A From Recovery」
    （列表是整行宽，能放下这个长标签；原来的按钮是半宽 + 54px 字体，放不下），
    执行 ramdisk 里的 /system/bin/twrp-set-slot-a.sh 直接写 GPT 的 AB 属性位
    （等价 fastboot --set-active=a），随后重启。

用法：
    python3 build_slot_a_reboot.py --base ../../boot-work/payload/T23-hint.img \
        --out ../../boot-work/payload/T24-slot-a.img
"""
import argparse
import os
import sys
import xml.etree.ElementTree as ET

import repack as R

HERE = os.path.dirname(os.path.abspath(__file__))

MODEL_OLD = 'Sharp R2C Compact 803SH'
MODEL_NEW = 'Sharp R2 Compact 803SH'

SLOT_SCRIPT_DST = 'system/bin/twrp-set-slot-a.sh'

SYSTEM_ITEM = '''				<listitem name="{@rb_system_btn=System}">
					<condition var1="tw_reboot_system" var2="1"/>
					<actions>
						<action function="set">tw_back=reboot</action>
						<action function="page">reboot_system_routine</action>
					</actions>
				</listitem>'''

SLOT_A_ITEM = '''				<listitem name="{@rb_slot_a_btn=Reboot Slot A From Recovery}">
					<condition var1="tw_has_boot_slots" var2="1"/>
					<actions>
						<action function="set">tw_back=reboot</action>
						<action function="set">tw_terminal_location=/</action>
						<action function="set">tw_action=terminalcommand</action>
						<action function="set">tw_action_param=/system/bin/twrp-set-slot-a.sh</action>
						<action function="set">tw_has_action2=1</action>
						<action function="set">tw_action2=reboot</action>
						<action function="set">tw_action2_param=system</action>
						<action function="set">tw_action_text1={@setting_slot_a=Setting Boot Slot A}</action>
						<action function="set">tw_action_text2={@setting_slot_a_note=Writing AB slot flags to boot_a/boot_b}</action>
						<action function="set">tw_complete_text1={@setting_slot_a_done=Boot Slot A Set}</action>
						<action function="set">tw_has_cancel=0</action>
						<action function="page">action_page</action>
					</actions>
				</listitem>'''


def fix_model(entries):
    """把所有文本条目里的错误型号串改掉，返回替换次数。"""
    count = 0
    for e in entries:
        try:
            text = e['data'].decode('utf-8')
        except UnicodeDecodeError:
            continue
        if MODEL_OLD not in text:
            continue
        count += text.count(MODEL_OLD)
        e['data'] = text.replace(MODEL_OLD, MODEL_NEW).encode('utf-8')
    return count


def drop_slot_a_button(xml_text):
    """删掉 Reboot 页里原 Slot A 按钮（备份页里也有同名按钮，按 tw_back=reboot 区分）。"""
    marker = '<text>{@boot_slot_a=Slot A}</text>'
    idx = xml_text.rfind(marker)
    if idx < 0:
        sys.exit('未找到 Slot A 按钮锚点，主题结构与预期不符')
    start = xml_text.rfind('<button style="main_button">', 0, idx)
    end = xml_text.find('</button>', idx)
    if start < 0 or end < 0:
        sys.exit('Slot A 按钮块边界解析失败')
    end += len('</button>')
    block = xml_text[start:end]
    if 'tw_back=reboot' not in block or 'tw_action_param=A' not in block:
        sys.exit('定位到的 Slot A 按钮不是 Reboot 页那一处，停止以免误改备份页')
    return xml_text[:start] + xml_text[end:]


def add_slot_a_item(xml_text):
    if 'Reboot Slot A From Recovery' in xml_text:
        sys.exit('Reboot 页已存在 Slot A 入口，没必要重复插入')
    if xml_text.count(SYSTEM_ITEM) != 1:
        sys.exit('System 列表项锚点不唯一（%d 处），停止' % xml_text.count(SYSTEM_ITEM))
    return xml_text.replace(SYSTEM_ITEM, SYSTEM_ITEM + '\n\n' + SLOT_A_ITEM, 1)


def patch_theme(entries):
    by_name = {e['name']: e for e in entries}
    t = by_name.get('twres/portrait.xml')
    if t is None:
        sys.exit('ramdisk 里没有 twres/portrait.xml')

    text = t['data'].decode('utf-8')
    text = drop_slot_a_button(text)
    text = add_slot_a_item(text)

    # 主题一旦不良构，TWRP 会整体回退到内置主题，必须校验
    ET.fromstring(text.encode('utf-8'))
    t['data'] = text.encode('utf-8')


def inject_slot_script(entries):
    src = os.path.join(HERE, '..', 'recovery', 'root', 'system', 'bin',
                       'twrp-set-slot-a.sh')
    with open(src, 'rb') as f:
        data = f.read()
    entries[:] = [e for e in entries if e['name'] != SLOT_SCRIPT_DST]
    entries.append({'name': SLOT_SCRIPT_DST, 'mode': 0o100755, 'data': data})


def check_model(entries):
    hits = []
    for e in entries:
        try:
            text = e['data'].decode('utf-8')
        except UnicodeDecodeError:
            continue
        for line in text.splitlines():
            if line.startswith('ro.product.model='):
                hits.append((e['name'], line))
    if not hits:
        sys.exit('ramdisk 里没有 ro.product.model，无法确认型号')
    bad = [h for h in hits if h[1] != 'ro.product.model=' + MODEL_NEW]
    if bad:
        sys.exit('型号仍不正确: %s' % bad)
    return hits


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--base', required=True)
    ap.add_argument('--out', required=True)
    a = ap.parse_args()

    M = R.parse(a.base)
    entries = R.cpio_entries(M['ramdisk'])
    names = {e['name'] for e in entries}
    print('base: %s（ramdisk %s, %d 条目）' % (a.base, M['fmt'], len(entries)))
    if 'twres/portrait.xml' not in names:
        sys.exit('base 不是 TWRP 独立 ramdisk（无 twres/portrait.xml）')
    if 'androidboot.slot_suffix=_a' not in M['cmdline']:
        sys.exit('base 的 cmdline 里没有 androidboot.slot_suffix=_a，不是预期的 b 槽镜像')

    replaced = fix_model(entries)
    if replaced == 0:
        sys.exit('没有找到 %r，base 可能已经改过' % MODEL_OLD)
    print('型号串替换: %d 处 %r -> %r' % (replaced, MODEL_OLD, MODEL_NEW))

    patch_theme(entries)
    print('主题: 已删除失效的 Slot A 按钮，Reboot 列表新增「Reboot Slot A From Recovery」')

    inject_slot_script(entries)
    print('已注入 ramdisk: %s (0755)' % SLOT_SCRIPT_DST)

    h = dict(M)
    h['ramdisk'] = R.cpio_build(entries)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    R.build(h, a.out)
    R.cleanup(h)

    # 重新拆包做本地校验
    V = R.parse(a.out)
    ve = R.cpio_entries(V['ramdisk'])
    for name, line in check_model(ve):
        print('  校验 OK: %s -> %s' % (name, line))
    vt = next(e for e in ve if e['name'] == 'twres/portrait.xml')['data'].decode('utf-8')
    assert 'Reboot Slot A From Recovery' in vt
    assert 'tw_action=terminalcommand' in vt
    assert 'tw_action_param=/system/bin/twrp-set-slot-a.sh' in vt
    assert '{@boot_slot_a=Slot A}</text>' not in vt.split('<page name="reboot">')[1].split('</page>')[0]
    vs = next(e for e in ve if e['name'] == SLOT_SCRIPT_DST)
    assert vs['mode'] & 0o777 == 0o755
    assert b'boot_a' in vs['data']
    assert 'androidboot.slot_suffix=_a' in V['cmdline']
    print('  校验 OK: 主题/脚本/cmdline 均符合预期')


if __name__ == '__main__':
    main()
