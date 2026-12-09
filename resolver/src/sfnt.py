"""WOFF/WOFF2 -> SFNT (TrueType/OpenType) for page.json fonts, which FORMAT wants as .ttf/.otf/.ttc.

    python3 -I sfnt.py <in.woff|in.woff2> <out>

WOFF2's stream is Brotli: where the Python module is missing, the brotli command line stands in for it.
"""
import shutil
import subprocess
import sys
import types

try:
    import brotli  # noqa: F401
except ImportError:
    exe = shutil.which("brotli") or "/opt/homebrew/bin/brotli"
    shim = types.ModuleType("brotli")
    shim.decompress = lambda b: subprocess.run([exe, "-d", "-c"], input=b, capture_output=True, check=True).stdout
    sys.modules["brotli"] = shim

from fontTools.ttLib import TTFont  # noqa: E402

font = TTFont(sys.argv[1])
font.flavor = None
font.save(sys.argv[2])
