#!/usr/bin/env python3
"""出包前自动累计 Build 号。

规则：
- 修复 bug：提交信息末尾写 `Build-Bump: 1`
- 新增功能：提交信息末尾写 `Build-Bump: 10`
- 同一提交里既修 bug 又加功能：写相加后的值，例如 `Build-Bump: 11`
- 纯文案/构建配置等不改 Build 号的提交：不写 `Build-Bump`

出包前在仓库根目录运行 `python3 ci/build-number.py`：
读取 `.build-number.json` 中上次已计入的提交，累计之后所有提交的 Build-Bump，
改写 `DarockBili.xcodeproj/project.pbxproj` 中所有非测试目标的 CURRENT_PROJECT_VERSION，
并更新 `.build-number.json`。之后提交变动的文件再触发构建即可。
"""
from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STATE_FILE = ROOT / ".build-number.json"
PBXPROJ = ROOT / "DarockBili.xcodeproj" / "project.pbxproj"


def run_git(*args: str) -> str:
    return subprocess.check_output(["git", "-C", str(ROOT), *args], text=True)


def main() -> int:
    state = json.loads(STATE_FILE.read_text(encoding="utf-8"))
    current_build = int(state["build"])
    last_commit = state["last_accounted_commit"]
    head = run_git("rev-parse", "HEAD").strip()

    pbx_text = PBXPROJ.read_text(encoding="utf-8")
    versions = [int(v) for v in re.findall(r"CURRENT_PROJECT_VERSION = (\d+);", pbx_text)]
    if not versions or max(versions) != current_build:
        print(
            f"[error] 状态文件 Build={current_build}，但工程里的最大 Build 是 "
            f"{max(versions) if versions else '无'}，请先核对 .build-number.json / project.pbxproj",
            file=sys.stderr,
        )
        return 1

    if last_commit == head:
        print(f"[ok] Build {current_build} 已是最新，无需变动")
        return 0

    try:
        log = run_git("log", "--reverse", "--format=%H%x1f%B%x1e", f"{last_commit}..HEAD")
    except subprocess.CalledProcessError:
        print(f"[ok] 无法读取 {last_commit[:7]} 之后的提交历史，Build 保持 {current_build}")
        return 0

    total = 0
    details: list[str] = []
    for record in log.split("\x1e"):
        record = record.strip("\n")
        if not record.strip():
            continue
        commit, body = record.split("\x1f", 1)
        bump = sum(int(x) for x in re.findall(r"^Build-Bump:\s*(\d+)\s*$", body, re.M))
        if bump:
            subject = body.strip().splitlines()[0] if body.strip() else ""
            details.append(f"  {commit[:7]} +{bump}  {subject}")
            total += bump

    if total == 0:
        print(f"[ok] 没有待计入的 Build-Bump，Build 保持 {current_build}")
        return 0

    new_build = current_build + total
    pattern = re.compile(rf"CURRENT_PROJECT_VERSION = {current_build};")
    new_pbx_text, replaced = pattern.subn(
        f"CURRENT_PROJECT_VERSION = {new_build};", pbx_text
    )
    if replaced == 0:
        print("[error] 工程里没有找到可更新的 CURRENT_PROJECT_VERSION", file=sys.stderr)
        return 1
    PBXPROJ.write_text(new_pbx_text, encoding="utf-8")

    state["build"] = new_build
    state["last_accounted_commit"] = head
    STATE_FILE.write_text(json.dumps(state, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    print("\n".join(details))
    print(f"[ok] Build {current_build} -> {new_build}（共 +{total}，更新 {replaced} 处配置）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
