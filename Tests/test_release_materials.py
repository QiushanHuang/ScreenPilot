"""Check the materials a reader receives, without a network or image libraries."""
import json
import re
import struct
import unittest
from urllib.parse import unquote
from xml.etree import ElementTree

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

    def test_language_sections_and_badges(self):
        text = (ROOT / "README.md").read_text(encoding="utf-8")
        en, cn = text.split('<a id="chinese"></a>')
        self.assertIn('<a id="english"></a>', en)
        self.assertNotRegex(re.sub(r'<[^>]+>', '', en), r'[\u3400-\u9fff]')
        self.assertIn("睡眠与恢复", cn)
        root = ROOT / "docs/images/badges"
        used = set()
        for content, suffix in ((en, ""), (cn, "-zh")):
            self.assertIn(f"docs/images/screen-tour{suffix}.gif", content)
            self.assertIn(f"docs/images/screen-tour{suffix}.png", content)
            self.assertEqual(content.count("/releases/download/"), 5)
            links = re.findall(r'<a href="([^"]+)"><img src="docs/images/badges/([^"]+)" alt="([^"]+)"', content)
            self.assertGreaterEqual(len(links), 15)
            self.assertTrue({"#english", "#chinese"} <= {link for link, _, _ in links})
            for _, name, alt in links:
                badge = ElementTree.parse(root / name).getroot()
                self.assertEqual(badge.attrib["role"], "img")
                self.assertTrue(badge.attrib["aria-label"] and alt)
                self.assertFalse(any("href" in key for node in badge.iter() for key in node.attrib))
                used.add(name)
        self.assertEqual(used, {file.name for file in root.glob("*.svg")})
        self.assertIn("v" + VERSION, (root / "version.svg").read_text(encoding="utf-8"))

    def test_banner_header_and_timing(self):
        for suffix in ("", "-zh"):
            with self.subTest(language=suffix):
                self._verify_banner(suffix)

    def _verify_banner(self, suffix):
        media = ROOT / "docs/images"
        gif = (media / f"screen-tour{suffix}.gif").read_bytes()
        png = (media / f"screen-tour{suffix}.png").read_bytes()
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
