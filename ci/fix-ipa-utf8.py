#!/usr/bin/env python3
"""把 ipa 里中文条目的 UTF-8 标志位补齐，再压成 zip。

macOS 自带 zip 会把中文文件名按 cp437 存且不打 0x800 标志，
WatchBridge / Sideloadly 签名时会报“找不到文件 …咔哩喵哩”。
用法: python3 ci/fix-ipa-utf8.py in.ipa out.zip
"""
import sys
import zipfile

UTF8_FLAG = 0x800


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: fix-ipa-utf8.py <in.ipa> <out.zip>")
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    total = converted = already = 0
    with zipfile.ZipFile(src) as zin, zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zout:
        for info in zin.infolist():
            total += 1
            name = info.filename
            flag = info.flag_bits
            if not (flag & UTF8_FLAG):
                try:
                    restored = name.encode("cp437").decode("utf-8")
                except (UnicodeEncodeError, UnicodeDecodeError):
                    restored = name
                if restored != name:
                    converted += 1
                    print("   cp437->utf8:", name, "->", restored)
                name = restored
            elif any(ord(ch) > 127 for ch in name):
                already += 1
            new = zipfile.ZipInfo(name)
            new.compress_type = zipfile.ZIP_DEFLATED
            new.date_time = info.date_time
            new.create_system = 3
            new.external_attr = 0o40755 << 16 if info.is_dir() else 0o100755 << 16
            new.flag_bits = flag | UTF8_FLAG
            zout.writestr(new, b"" if info.is_dir() else zin.read(info))

    print(f"条目 {total}｜需要还原 {converted}｜原本就带标志 {already}")
    with zipfile.ZipFile(dst) as z:
        bad = [
            i.filename
            for i in z.infolist()
            if any(ord(ch) > 127 for ch in i.filename) and not (i.flag_bits & UTF8_FLAG)
        ]
        print(f"仍缺标志的中文条目 {len(bad)}")
        for b in bad[:5]:
            print("   ", b)
        if bad:
            return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
