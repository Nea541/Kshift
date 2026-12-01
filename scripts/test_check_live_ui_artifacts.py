#!/usr/bin/env python3
"""Run the macOS ImageIO and iOS AX evidence regressions without launching the GUI."""

import importlib.util
import json
import random
import shutil
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest
import zlib


spec = importlib.util.spec_from_file_location("check_live_ui_artifacts", Path(__file__).with_name("check-live-ui-artifacts.py"))
validator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validator)


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def png_header(width, height):
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))


def png(width, height, pixels):
    return png_header(width, height) + chunk(b"IDAT", zlib.compress(pixels)) + PNG_END


PNG_END = chunk(b"IEND", b"")
EVIDENCE = Path(__file__).resolve().parents[1] / "docs/evidence"
REAL_IOS = EVIDENCE / "gui-mcp-live/ios/ios-mcp-after.png"
REAL_MAC = EVIDENCE / "gui-mcp-live/macos/macos-after.png"


@unittest.skipUnless(Path("/usr/bin/sips").is_file(), "requires macOS ImageIO")
class LiveUIArtifactTests(unittest.TestCase):
    def test_valid_header_without_pixels_is_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            image = Path(temp) / "capture.png"
            image.write_bytes(png_header(1206, 2622) + b"not pixels" * 8 + PNG_END)
            with self.assertRaisesRegex(ValueError, "PNG pixel decode failed"):
                validator.screenshot(image)

    def test_tiny_and_one_row_pngs_are_rejected(self):
        cases = ((1, 1), (8, 8), (1206, 1))
        with tempfile.TemporaryDirectory() as temp:
            image = Path(temp) / "capture.png"
            for width, height in cases:
                with self.subTest(width=width, height=height):
                    rows = (b"\0" + bytes([31, 126, 202]) * width) * height
                    image.write_bytes(png(width, height, rows))
                    with self.assertRaisesRegex(ValueError, "outside fixture screen bounds"):
                        validator.screenshot(image)

    def test_blank_line_and_random_noise_at_screen_size_are_rejected(self):
        width, height = 360, 640
        blank_row = b"\0" + bytes([8, 181, 239]) * width
        rng = random.Random(192)
        line = b"\0" + rng.getrandbits(width * 24).to_bytes(width * 3, "little")
        cases = ((blank_row * height, "lack distributed detail"),
                 (blank_row * 100 + line + blank_row * (height - 101), "lack distributed detail"),
                 (b"".join(b"\0" + rng.getrandbits(width * 24).to_bytes(width * 3, "little") for _ in range(height)), "lack local structure"))
        with tempfile.TemporaryDirectory() as temp:
            image = Path(temp) / "capture.png"
            for rows, reason in cases:
                with self.subTest(reason=reason):
                    image.write_bytes(png(width, height, rows))
                    with self.assertRaisesRegex(ValueError, reason):
                        validator.screenshot(image)

    def test_real_mobile_and_desktop_pngs_pass(self):
        ios = validator.screenshot(REAL_IOS)
        self.assertEqual((ios["width"], ios["height"]), (1206, 2622))
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "macos-1778.png"
            subprocess.run(["/usr/bin/sips", "-z", "1000", "1778", str(REAL_MAC), "--out", str(path)],
                           check=True, capture_output=True)
            result = validator.screenshot(path)
            self.assertEqual((result["width"], result["height"]), (1778, 1000))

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
                    shutil.copyfile(REAL_IOS, attachments / (label + suffix))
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
