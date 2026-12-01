#!/usr/bin/env python3
"""Run the macOS ImageIO and iOS AX evidence regressions without launching the GUI."""

import importlib.util
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zlib


spec = importlib.util.spec_from_file_location("check_live_ui_artifacts", Path(__file__).with_name("check-live-ui-artifacts.py"))
validator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validator)


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


PNG_HEADER = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
PNG_END = chunk(b"IEND", b"")
PNG_COMPLETE = PNG_HEADER + chunk(b"IDAT", zlib.compress(b"\x00\x10\x76\xfe")) + PNG_END


@unittest.skipUnless(Path("/usr/bin/sips").is_file(), "requires macOS ImageIO")
class LiveUIArtifactTests(unittest.TestCase):
    def test_png_with_valid_header_and_end_without_pixels_is_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            image = Path(temp) / "capture.png"
            image.write_bytes(PNG_COMPLETE)
            self.assertEqual(validator.screenshot(image)["width"], 1)
            image.write_bytes(PNG_HEADER + b"not pixels" * 3 + PNG_END)
            with self.assertRaisesRegex(ValueError, "PNG pixel decode failed"):
                validator.screenshot(image)

    def test_ax_version_requires_exact_value_field(self):
        with tempfile.TemporaryDirectory() as temp:
            output = Path(temp)
            attachments = output / "attachments"
            attachments.mkdir()
            task = {"id": "a-task", "title": "iOS test task", "version": 1}
            manifest = []
            for label, suffix in (("ios-mcp-before", ".png"), ("ios-mcp-after", ".png"), ("ios-mcp-ax", ".txt")):
                manifest.append({"suggestedHumanReadableName": label + "_0_fixture" + suffix,
                                 "exportedFileName": label + suffix, "isAssociatedWithFailure": False})
                if suffix == ".png":
                    (attachments / (label + suffix)).write_bytes(PNG_COMPLETE)
            (attachments / "manifest.json").write_text(json.dumps([
                {"testIdentifier": "KshiftIOSUITests/testLiveMCPGuiWrite()", "attachments": manifest}
            ]))
            ax = attachments / "ios-mcp-ax.txt"
            for version in (1, 10):
                ax.write_text("Other, identifier: 'task-a-task', label: 'iOS test task，待处理', "
                              f"value: 负责人 Mia Chen，版本 {version}，有备注\n"
                              "StaticText, identifier: 'daily-task-count', label: '当日任务 4'\n", encoding="utf-8")
                if version == 1:
                    self.assertEqual(len(validator.verify_ios(output, task)), 2)
                else:
                    with self.assertRaisesRegex(ValueError, "missing the created task, status or version"):
                        validator.verify_ios(output, task)


if __name__ == "__main__":
    unittest.main()
