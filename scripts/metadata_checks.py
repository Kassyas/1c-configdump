# -*- coding: utf-8 -*-
"""Совместимая точка входа и импорт: from metadata_checks import ..."""
from __future__ import annotations

import sys
from pathlib import Path

_python_lib = Path(__file__).resolve().parent / "lib" / "python"
_path = str(_python_lib)
if _path not in sys.path:
    sys.path.insert(0, _path)

from configdump.metadata_checks import *  # noqa: F401,F403
from configdump.metadata_checks import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main())
