import struct
import tempfile
import unittest
import zlib
from pathlib import Path
from unittest.mock import patch

from tools import sdk_pack


DESCRIPTOR = """[information]
projectname=demo
filename=demo.mrp
appname=Demo
appid=123456
version=7
vendor=Test
description=Test project

[files]
file00=start.mr
file01=资料.bin
"""


def read_package(path):
    data = path.read_bytes()
    if data[:4] != b"MRPG":
        raise ValueError("Invalid package signature")
    index_end, total, position = struct.unpack_from("<III", data, 4)
    if total != len(data):
        raise ValueError("Invalid package length")
    saved_crc = struct.unpack_from("<I", data, 84)[0]
    crc_data = bytearray(data)
    crc_data[84:88] = b"\0" * 4
    if saved_crc != zlib.crc32(crc_data):
        raise ValueError("Invalid package CRC")
    entries = {}
    while position < index_end + 8:
        size = struct.unpack_from("<I", data, position)[0]
        position += 4
        name = data[position:position + size - 1].decode("gbk")
        position += size
        offset, length, _ = struct.unpack_from("<III", data, position)
        position += 12
        entries[name] = data[offset:offset + length]
    if position != index_end + 8:
        raise ValueError("Invalid package index")
    return data, entries


class ProjectPackingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.project = self.base / "project"
        self.project.mkdir()
        (self.project / "start.mr").write_bytes(b"example source")
        (self.project / "资料.bin").write_bytes(b"resource")
        self.output = self.base / "app.mrp"

    def test_descriptor_selects_resources_and_writes_header_and_crc(self):
        (self.project / "project.mpr").write_text(DESCRIPTOR, encoding="utf-8")
        (self.project / "unused.txt").write_text("not packaged", encoding="utf-8")
        sdk_pack.pack_project(self.project, self.output)
        data, entries = read_package(self.output)
        self.assertEqual(entries, {"start.mr": b"example source", "资料.bin": b"resource"})
        self.assertEqual(data[16:25], b"demo.mrp\0")
        self.assertEqual(data[28:33], b"Demo\0")
        self.assertEqual(struct.unpack_from("<II", data, 68), (123456, 7))
        self.assertEqual(struct.unpack_from(">II", data, 192), (123456, 7))
        self.assertEqual(data[88:93], b"Test\0")
        self.assertEqual(data[128:141], b"Test project\0")

    def test_legacy_directory_pack_and_no_overwrite(self):
        sdk_pack.pack_project(self.project, self.output)
        _, entries = read_package(self.output)
        self.assertEqual(entries, {"start.mr": b"example source", "资料.bin": b"resource"})
        with self.assertRaises(FileExistsError):
            sdk_pack.pack_project(self.project, self.output)
        with self.assertRaisesRegex(ValueError, "outside"):
            sdk_pack.pack_project(self.project, self.project / "app.mrp")

    def test_invalid_descriptor_fails_without_output(self):
        descriptor = self.project / "project.mpr"
        for invalid in (
            DESCRIPTOR.replace("file01=资料.bin", "file01=../outside"),
            DESCRIPTOR.replace("file00=start.mr", "file00=missing.mr"),
            DESCRIPTOR.replace("appid=123456", "appid=-1"),
            DESCRIPTOR.replace("appname=Demo", "appname=" + "X" * 24),
            DESCRIPTOR.replace("file01=资料.bin", "file01=start.mr"),
        ):
            with self.subTest(invalid=invalid):
                descriptor.write_text(invalid, encoding="utf-8")
                with self.assertRaises(ValueError):
                    sdk_pack.pack_project(self.project, self.output)
                self.assertFalse(self.output.exists())

    def test_resource_limit_fails_without_output(self):
        with patch.object(sdk_pack, "MAX_RESOURCE", 4):
            with self.assertRaisesRegex(ValueError, "Resource exceeds"):
                sdk_pack.pack_project(self.project, self.output)
        self.assertFalse(self.output.exists())


if __name__ == "__main__":
    unittest.main()
