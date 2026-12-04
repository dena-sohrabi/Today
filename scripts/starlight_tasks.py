#!/usr/bin/env python3
"""Old name of today_tasks.py, kept so automations that call it keep working."""
from pathlib import Path
import runpy
import sys

sys.argv[0] = str(Path(__file__).resolve().with_name('today_tasks.py'))
runpy.run_path(sys.argv[0], run_name='__main__')
