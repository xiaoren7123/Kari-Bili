#!/usr/bin/env python3
"""把 Payload 打成 KariBili-unsigned.ipa。

为什么要自己打而不是 `zip -r`：
macOS 自带的 zip 给含中文的条目名（手表 App 目录名是「咔哩喵哩.app」）写入时
不一定带 zip 的 UTF-8 通用标志位（bit 11）。Windows 上的签名工具（WatchBridge /
isideload，rust zip crate）读到没有该标志位的名字时会按 CP437 解码，中文目录名变成
「σû╡σô⌐σû╡σô⌐.app」，随后拼路径找不到里面的可执行文件，报：
    Failed to sign app / I/O error ... Watch/<乱码中文>.app/咔哩喵哩

Python 的 zipfile 在条目名含非 ASCII 时会自动写 UTF-8 并置 bit 11，所以这里用它打包。
"""
import os
import zipfile

ROOT = os.environ.get("CM_BUILD_DIR", os.getcwd())
SRC = os.path.join(ROOT, "Payload")
OUT = os.path.join(ROOT, "KariBili-unsigned.ipa")

if not os.path.isdir(SRC):
    raise SystemExit(f"Payload 目录不存在: {SRC}")

if os.path.exists(OUT):
    os.remove(OUT)

dir_count = 0
file_count = 0
with zipfile.ZipFile(OUT, "w", zipfile.ZIP_DEFLATED, allowZip64=True) as z:
    for dirpath, dirnames, filenames in os.walk(SRC):
        rel_dir = os.path.relpath(dirpath, ROOT).replace(os.sep, "/")
        if rel_dir == "Payload":
            pass
        else:
            zi = zipfile.ZipInfo(rel_dir + "/")
            zi.external_attr = (0o40755 << 16) | 0x10
            zi.compress_type = zipfile.ZIP_STORED
            z.writestr(zi, b"")
            dir_count += 1
        for name in sorted(filenames):
            full = os.path.join(dirpath, name)
            arc = os.path.normpath(os.path.join(rel_dir, name)).replace(os.sep, "/")
            st = os.stat(full)
            zi = zipfile.ZipInfo(arc)
            zi.external_attr = (0o755 << 16) if (st.st_mode & 0o111) else (0o644 << 16)
            zi.compress_type = zipfile.ZIP_DEFLATED
            with open(full, "rb") as f:
                z.writestr(zi, f.read())
            file_count += 1

print(f"[ok] 目录 {dir_count} 个、文件 {file_count} 个 -> {OUT}")
print(f"[ok] 体积 {os.path.getsize(OUT) / 1024 / 1024:.1f} MB")

with zipfile.ZipFile(OUT) as z:
    bad = [i.filename for i in z.infolist() if not i.filename.isascii() and not (i.flag_bits & 0x800)]
    names = [i.filename for i in z.infolist() if "Watch/" in i.filename][:3]
    print("[check] 非 ASCII 但缺 UTF-8 标志的条目:", bad if bad else "无")
    print("[check] 手表目录样例:", names)
    if bad:
        raise SystemExit("打包结果仍缺 UTF-8 标志位")
