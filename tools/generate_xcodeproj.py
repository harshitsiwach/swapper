#!/usr/bin/env python3
"""Keep the original regeneration command; project.yml owns all targets and packages."""
from pathlib import Path
import shutil
import subprocess


def main() -> int:
    xcodegen = shutil.which('xcodegen')
    if not xcodegen:
        raise SystemExit('Install XcodeGen first: brew install xcodegen')
    root = Path(__file__).resolve().parents[1]
    return subprocess.call([xcodegen, 'generate'], cwd=root)


if __name__ == '__main__':
    raise SystemExit(main())
