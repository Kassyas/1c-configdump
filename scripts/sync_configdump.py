# -*- coding: utf-8 -*-
"""Точка входа: python scripts/sync_configdump.py"""
from __future__ import annotations

import sys
from pathlib import Path

_python_lib = Path(__file__).resolve().parent / "lib" / "python"
_path = str(_python_lib)
if _path not in sys.path:
    sys.path.insert(0, _path)

from configdump.sync import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main())
