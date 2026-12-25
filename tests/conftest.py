import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# The HA-independent core is importable on its own, so test_core.py doesn't need Home Assistant.
sys.path.insert(0, str(ROOT / "custom_components" / "eink_calendar"))
sys.path.insert(0, str(ROOT))
