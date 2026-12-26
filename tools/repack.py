#!/usr/bin/env python3
"""boot 镜像拆包/重打包工具（重建版）。

设计要点：
  * 不手写 boot header 结构体，改用 unpack_bootimg --format=mkbootimg 输出的
    mkbootimg 参数，避免 header v0..v4 的版本兼容问题；
  * ramdisk 的压缩格式自动识别（gzip / lz4 / zstd），重打包时沿用原格式；
  * cpio 按 newc 规范自建 parser/builder，保证修改后条目顺序与属性可控。

对外接口（供 build_t*.py 使用）：
    M = parse(img)                 -> {'args', 'cmdline', 'ramdisk', 'fmt', 'workdir'}
    es = cpio_entries(M['ramdisk'])-> [{'name', 'mode', 'data'}, ...]
    raw = cpio_build(es)           -> bytes（未压缩 cpio）
    h = dict(M); h['ramdisk'] = raw; h['cmdline'] = '...'
    build(h, out_path)
"""
import gzip
import io
import os
import shlex
import shutil
import subprocess
import tempfile

NEWC_MAGIC = b'070701'


def _detect_fmt(blob):
    if blob[:2] == b'\x1f\x8b':
        return 'gzip'
    if blob[:4] == b'\x04\x22\x4d\x18':
        return 'lz4'
    if blob[:4] == b'\x28\xb5\x2f\xfd':
        return 'zstd'
    if blob[:6] == b'070701':
        return 'none'
    return 'none'


def _decompress(blob, fmt):
    if fmt == 'gzip':
        return gzip.decompress(blob)
    if fmt == 'lz4':
        return subprocess.run(['lz4', '-d', '-c'], input=blob,
                              capture_output=True, check=True).stdout
    if fmt == 'zstd':
        return subprocess.run(['zstd', '-d', '-c'], input=blob,
                              capture_output=True, check=True).stdout
    return blob


def _compress(blob, fmt):
    if fmt == 'gzip':
        buf = io.BytesIO()
        # mtime=0 保证输出可复现
        with gzip.GzipFile(fileobj=buf, mode='wb', compresslevel=9, mtime=0) as f:
            f.write(blob)
        return buf.getvalue()
    if fmt == 'lz4':
        return subprocess.run(['lz4', '-l', '-9', '-c'], input=blob,
                              capture_output=True, check=True).stdout
    if fmt == 'zstd':
        return subprocess.run(['zstd', '-19', '-c'], input=blob,
                              capture_output=True, check=True).stdout
    return blob


def parse(img):
    """拆包。返回可修改的字典，args 为 mkbootimg 参数列表。"""
    workdir = tempfile.mkdtemp(prefix='bootimg_')
    p = subprocess.run(['unpack_bootimg', '--boot_img', img,
                        '--out', workdir, '--format=mkbootimg'],
                       capture_output=True, text=True, check=True)
    args = shlex.split(p.stdout)
    if '--cmdline' in args:
        cmdline = args[args.index('--cmdline') + 1]
    else:
        cmdline = ''
        args += ['--cmdline', '']

    rd_path = os.path.join(workdir, 'ramdisk')
    with open(rd_path, 'rb') as f:
        ramdisk = f.read()
    fmt = _detect_fmt(ramdisk)

    return {'args': args, 'cmdline': cmdline, 'ramdisk': ramdisk,
            'fmt': fmt, 'workdir': workdir}


def cpio_entries(blob, fmt=None):
    """解析 newc cpio。blob 可为压缩或未压缩。"""
    fmt = fmt or _detect_fmt(blob)
    data = _decompress(blob, fmt)
    out, i = [], 0
    while True:
        if data[i:i + 6] != NEWC_MAGIC:
            raise ValueError('cpio 魔数不符 @%d' % i)
        f = [int(data[i + 6 + 8 * k:i + 14 + 8 * k], 16) for k in range(13)]
        namesize, filesize = f[11], f[6]
        name = data[i + 110:i + 110 + namesize - 1].decode('utf-8', 'replace')
        hdr_end = i + 110 + namesize
        hdr_end = (hdr_end + 3) & ~3
        body = data[hdr_end:hdr_end + filesize]
        i = (hdr_end + filesize + 3) & ~3
        if name == 'TRAILER!!!':
            break
        out.append({'name': name, 'mode': f[1], 'data': body})
    return out


def cpio_build(entries):
    """生成 newc cpio（未压缩）。"""
    buf = bytearray()

    def put(name, mode, data, ino):
        namez = name.encode() + b'\x00'
        hdr = NEWC_MAGIC + b''.join(
            ('%08X' % v).encode() for v in (
                ino, mode, 0, 0, 1, 0, len(data),
                0, 0, 0, 0, len(namez), 0))
        buf.extend(hdr)
        buf.extend(namez)
        hdrlen = len(hdr) + len(namez)
        buf.extend(b'\x00' * (((hdrlen + 3) & ~3) - hdrlen))
        buf.extend(data)
        buf.extend(b'\x00' * ((-len(data)) % 4))

    for ino, e in enumerate(entries, start=1):
        put(e['name'], e['mode'], e['data'], ino)
    put('TRAILER!!!', 0, b'', len(entries) + 1)
    return bytes(buf)


def build(h, out_path):
    """重打包。h['ramdisk'] 可为未压缩 cpio 或已是压缩流（parse 的原始值）。"""
    blob = h['ramdisk']
    if _detect_fmt(blob) == 'none':
        blob = _compress(blob, h['fmt'])
    rd_path = os.path.join(h['workdir'], 'ramdisk')
    with open(rd_path, 'wb') as f:
        f.write(blob)

    args = list(h['args'])
    args[args.index('--cmdline') + 1] = h['cmdline']
    cmd = ['mkbootimg'] + args + ['-o', out_path]
    subprocess.run(cmd, capture_output=True, check=True)
    print('已生成 %s (%d 字节, 头部剩余空间可用)' % (out_path, os.path.getsize(out_path)))
    return out_path


def cleanup(h):
    shutil.rmtree(h['workdir'], ignore_errors=True)
