"""Photo library for the screensaver: finds, resizes and dates pictures in one folder.

The folder is normally a NAS share mounted by Home Assistant under /media.
Originals are only ever read. Photos are addressed by a hash of their path, so
a request can never name an arbitrary file.
"""

from __future__ import annotations

import hashlib
import io
import os
from collections import OrderedDict
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

from PIL import Image, ImageOps

EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp"}
HEIF_EXTENSIONS = {".heic", ".heif"}
# Synology thumbnail folders and recycle bins, plus macOS/Windows leftovers.
SKIP_DIRS = {"@eadir", "#recycle", "#snapshot", "$recycle.bin", "@tmp"}
MAX_FILES = 50_000
CACHE_ITEMS = 24
_EXIF_IFD, _DATE_ORIGINAL, _DATE = 0x8769, 0x9003, 0x0132


@dataclass(frozen=True)
class Photo:
    data: bytes
    taken: str  # "2019-07-04" or ""
    album: str  # name of the folder that holds the picture


def heif_available() -> bool:
    try:
        from pillow_heif import register_heif_opener
    except ImportError:
        return False
    register_heif_opener()
    return True


class PhotoLibrary:
    """All methods are blocking: call them from an executor thread."""

    def __init__(self, folder: str, heif: bool = False) -> None:
        self.root = Path(folder)
        self.extensions = EXTENSIONS | (HEIF_EXTENSIONS if heif else set())
        self.files: dict[str, str] = {}
        self.error: str = ""
        self._cache: OrderedDict[tuple[str, int, int], Photo] = OrderedDict()

    def scan(self) -> int:
        """List the folder and its subfolders. Keeps the old list if the NAS is unreachable."""
        errors: list[OSError] = []
        found: dict[str, str] = {}
        for base, dirs, names in os.walk(self.root, onerror=errors.append):
            dirs[:] = [d for d in dirs if d.lower() not in SKIP_DIRS and not d.startswith(".")]
            for name in names:
                if name.startswith(".") or os.path.splitext(name)[1].lower() not in self.extensions:
                    continue
                rel = os.path.relpath(os.path.join(base, name), self.root)
                found[hashlib.sha1(rel.encode("utf-8", "surrogateescape")).hexdigest()[:16]] = rel
                if len(found) >= MAX_FILES:
                    break
            if len(found) >= MAX_FILES:
                break
        if found or not errors:
            self.files = found
            self.error = "" if found else "No pictures found in this folder"
        else:
            self.error = f"Can't read {self.root}: {errors[0].strerror}"
        return len(self.files)

    def load(self, photo_id: str, width: int, height: int) -> Photo | None:
        """Return one picture, upright and shrunk to fit width x height, as JPEG."""
        rel = self.files.get(photo_id)
        if rel is None:
            return None
        key = (photo_id, width, height)
        if key in self._cache:
            self._cache.move_to_end(key)
            return self._cache[key]
        try:
            with Image.open(self.root / rel) as src:
                exif = src.getexif()
                taken = _taken(exif.get_ifd(_EXIF_IFD).get(_DATE_ORIGINAL) or exif.get(_DATE))
                # Lets the JPEG decoder skip detail that would be thrown away; much faster over a NAS.
                src.draft("RGB", (max(width, height), max(width, height)))
                img = ImageOps.exif_transpose(src)
                img.thumbnail((width, height), Image.Resampling.LANCZOS)
                icc = src.info.get("icc_profile")
                buf = io.BytesIO()
                img.convert("RGB").save(buf, "JPEG", quality=86, icc_profile=icc)
        except (OSError, ValueError, SyntaxError, Image.DecompressionBombError):
            return None
        parent = Path(rel).parent.name
        photo = Photo(buf.getvalue(), taken, parent)
        self._cache[key] = photo
        while len(self._cache) > CACHE_ITEMS:
            self._cache.popitem(last=False)
        return photo


def _taken(raw: object) -> str:
    try:
        return datetime.strptime(str(raw)[:10], "%Y:%m:%d").date().isoformat()
    except ValueError:
        return ""
