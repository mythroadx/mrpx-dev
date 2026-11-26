#!/usr/bin/env python3
"""Pack an SDK project, optionally using its project.mpr descriptor."""

import argparse
import configparser
import struct
import sys
import zlib
from pathlib import Path, PurePosixPath

MAX_RESOURCE = 16 * 1024 * 1024
MAX_ARCHIVE = 256 * 1024 * 1024
MAX_ENTRIES = 100_000
RUNTIME_MAX_FILENAME = 128


def files_from_directory(root: Path, selected_paths: list[Path] | None = None
                         ) -> tuple[bytearray, list[tuple[bytes, int, bytes]]]:
    if selected_paths is not None:
        for path in selected_paths:
            if not path.is_file():
                raise ValueError(f"Selected resource is not a file: {path}")
    candidates = (p for p in root.rglob("*") if p.is_file()) if selected_paths is None else selected_paths
    paths = sorted(candidates, key=lambda p: p.relative_to(root).as_posix())
    if not paths or len(paths) > MAX_ENTRIES:
        raise ValueError("Input directory is empty or has too many files")
    header = bytearray(240)
    header[:4] = b"MRPG"
    header[16:25] = b"pack.mrp\0"
    header[28:37] = b"MRP pack\0"
    files = []
    for path in paths:
        relative = path.relative_to(root)
        if path.is_symlink() or any((root / p).is_symlink() for p in relative.parents if str(p) != "."):
            raise ValueError(f"Symlink not allowed: {relative}")
        if path.stat().st_size > MAX_RESOURCE:
            raise ValueError(f"Resource exceeds {MAX_RESOURCE} bytes: {relative}")
        name = relative.as_posix().encode("gbk")
        if not name or b"\0" in name or len(name) + 1 >= RUNTIME_MAX_FILENAME:
            raise ValueError(f"Resource name exceeds the archived runtime limit: {relative}")
        files.append((name + b"\0", 0, path.read_bytes()))
    return header, files


def build_archive(header: bytearray, files: list[tuple[bytes, int, bytes]]) -> bytes:
    index_start = len(header)
    index_end = index_start + sum(16 + len(name) for name, _, _ in files)
    index, records = bytearray(), bytearray()
    for name, reserved, payload in files:
        prefix = struct.pack("<I", len(name)) + name + struct.pack("<I", len(payload))
        offset = index_end + len(records) + len(prefix)
        if offset + len(payload) > min(MAX_ARCHIVE, 0xffffffff):
            raise ValueError("Packed archive exceeds supported size")
        index += struct.pack("<I", len(name)) + name
        index += struct.pack("<III", offset, len(payload), reserved)
        records += prefix + payload
    total = index_end + len(records)
    if total > min(MAX_ARCHIVE, 0xffffffff):
        raise ValueError("Packed archive exceeds supported size")
    struct.pack_into("<III", header, 4, index_end - 8, total, index_start)
    result = bytearray(header + index + records)
    struct.pack_into("<I", result, 84, zlib.crc32(result))
    return bytes(result)


def pack_project(root: Path, output: Path) -> None:
    if not root.is_dir():
        raise ValueError(f"Input is not a directory: {root}")
    if output.resolve().is_relative_to(root.resolve()):
        raise ValueError("Output archive must be outside the input directory")
    if (root / "mrp-manifest.json").exists():
        raise ValueError("mrp-manifest.json is reserved and cannot be used in an SDK project")
    descriptor = root / "project.mpr"
    if descriptor.is_symlink():
        raise ValueError("project.mpr must not be a symlink")
    if descriptor.exists() and not descriptor.is_file():
        raise ValueError("project.mpr must be a file")
    if not descriptor.is_file():
        header, files = files_from_directory(root)
        result = build_archive(header, files)
        with output.open("xb") as stream:
            stream.write(result)
        return

    config = configparser.ConfigParser(interpolation=None, strict=True)
    with descriptor.open(encoding="utf-8-sig") as source:
        config.read_file(source)
    if config.defaults() or set(config.sections()) != {"information", "files"}:
        raise ValueError("project.mpr must contain only [information] and [files]")
    info = config["information"]
    fields = {"projectname", "filename", "appname", "appid", "version", "vendor", "description"}
    if set(info) != fields:
        raise ValueError("[information] must contain exactly: " + ", ".join(sorted(fields)))

    selected = []
    seen = set()
    for key, value in config["files"].items():
        if not key.startswith("file") or not key[4:].isdecimal():
            raise ValueError(f"Invalid [files] entry: {key}")
        path = PurePosixPath(value.strip().replace("\\", "/"))
        name = path.as_posix()
        if path.is_absolute() or ".." in path.parts or ":" in name or name == "project.mpr":
            raise ValueError(f"Invalid project file: {value}")
        if name in seen or not (root / name).is_file():
            raise ValueError(f"Duplicate or missing project file: {name}")
        selected.append(root / name)
        seen.add(name)
    if "start.mr" not in seen:
        raise ValueError("[files] must include start.mr")
    header, files = files_from_directory(root, selected)
    for key, offset, width in (("filename", 16, 12), ("appname", 28, 24),
                               ("vendor", 88, 40), ("description", 128, 64)):
        text = info[key].strip()
        if not text or "\0" in text:
            raise ValueError(f"{key} must not be empty or contain NUL")
        encoded = text.encode("gbk")
        if len(encoded) >= width:
            raise ValueError(f"{key} must fit in {width - 1} GBK bytes")
        if key == "filename" and (Path(text).name != text or not text.lower().endswith(".mrp")
                                   or "/" in text or "\\" in text):
            raise ValueError("filename must be a plain .mrp filename")
        header[offset:offset + width] = encoded.ljust(width, b"\0")
    if not info["projectname"].strip():
        raise ValueError("projectname must not be empty")
    for key, little, big in (("appid", 68, 192), ("version", 72, 196)):
        text = info[key].strip()
        if not text.isascii() or not text.isdecimal():
            raise ValueError(f"{key} must be a decimal integer")
        value = int(text)
        if value > 0xffffffff:
            raise ValueError(f"{key} exceeds 32 bits")
        struct.pack_into("<I", header, little, value)
        struct.pack_into(">I", header, big, value)

    result = build_archive(header, files)
    with output.open("xb") as stream:
        stream.write(result)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        pack_project(args.project, args.output)
    except (OSError, ValueError, UnicodeError, configparser.Error) as error:
        parser.exit(2, f"error: {error}\n")
    print(f"Packed {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
