# -*- coding: utf-8 -*-
"""Пути пакета: каталог scripts (CLI-обёртки, Normalize, точки входа Python)."""
from pathlib import Path

PACKAGE_DIR = Path(__file__).resolve().parent
# configdump -> python -> lib -> scripts
SCRIPTS_DIR = PACKAGE_DIR.parents[2]
LIB_DIR = PACKAGE_DIR.parents[1]
PYTHON_LIB_DIR = PACKAGE_DIR.parent

# Имена корней выгрузки по умолчанию (переопределяются CLI/настройками).
DEFAULT_MAIN_CONFIG_ROOT = "Конфигурация"
DEFAULT_EXTENSION_ROOT = "Расширение"
