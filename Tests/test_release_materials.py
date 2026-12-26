"""Check the materials a reader receives, without a network or image libraries."""
import json
import re
import struct
import unittest
from urllib.parse import unquote

from scripts.package_support import PUBLIC, ROOT, VERSION, check_build_paths, portable_readme


class ReleaseMaterialsTest(unittest.TestCase):
    def test_links_and_download_names(self):
        notes = ROOT / "docs" / "releases" / f"v{VERSION}.md"
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn(f"docs/releases/{notes.name}", readme)
        self.assertIn("prefers-reduced-motion: reduce", readme)
        self.assertNotIn("<img", portable_readme())
        self.assertEqual(json.loads((ROOT / "Config/VerifiedInputs.example.json").read_bytes()), [])
        expected = {"SHA256SUMS.txt"} | {
            f"ScreenPilot-{VERSION}-{suffix}" for suffix in
            ["macOS-arm64.dmg", "macOS-arm64.zip", "Windows.zip", "WindowsBridge-source.zip"]
        }
        base = f"{PUBLIC}/releases/download/v{VERSION}/"
        for source in (ROOT / "README.md", notes):
            text = source.read_text(encoding="utf-8")
            links = re.findall(r'(?:\]\(|(?:src|srcset|href)=")([^)"\s]+)', text)
            self.assertEqual({link[len(base):] for link in links if link.startswith(base)}, expected)
            for link in links:
                if link.startswith(("https://", "#")):
                    continue
                target = source.parent / unquote(link.split("#", 1)[0])
                self.assertTrue(target.is_file(), target)

    def test_symbols_do_not_include_developer_paths(self):
        for codec in ("utf-8", "utf-16le"):
            check_build_paths(b"ScreenPilot\x00", "clean")
            with self.assertRaises(ValueError):
                check_build_paths(b"\x00" + "/Users/example/obj/app.pdb".encode(codec), "dirty")

    def test_banner_header_and_timing(self):
        media = ROOT / "docs/images"
        gif = (media / "screen-tour.gif").read_bytes()
        png = (media / "screen-tour.png").read_bytes()
        self.assertEqual(gif[:6], b"GIF89a")
        self.assertEqual(struct.unpack_from("<HH", gif, 6), (1440, 320))
        self.assertEqual(struct.unpack_from(">II", png, 16), (1440, 320))
        self.assertIn(b"NETSCAPE2.0\x03\x01\x00\x00", gif)  # loop forever

        def palette_len(flags):
            return 3 << ((flags & 7) + 1) if flags & 128 else 0

        # Skip each color table and image payload, never search compressed
        # bytes for frame markers. GIF delays are in hundredths of a second.
        offset = 13 + palette_len(gif[10])
        delays = []
        delay = None
        while gif[offset] != 0x3B:
            if gif[offset] == 0x21:
                if gif[offset + 1] == 0xF9:
                    delay = struct.unpack_from("<H", gif, offset + 4)[0]
                offset += 2
            else:
                self.assertEqual(gif[offset], 0x2C)
                delays.append(delay)
                delay = None
                offset += 11 + palette_len(gif[offset + 9])
            while gif[offset]:
                offset += 1 + gif[offset]
            offset += 1
        self.assertEqual(offset + 1, len(gif))
        self.assertEqual(delays, [4] * 352)
