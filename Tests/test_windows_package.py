from pathlib import Path
import re
import struct
import unittest
from xml.etree import ElementTree
import zipfile
from io import BytesIO

from scripts.package_support import SOURCE_FILES, VERSION, write_windows_bundle


class PackageTest(unittest.TestCase):
    def test_ready_to_run(self):
        package = Path('dist/ScreenPilot-Windows.zip')
        self.assertTrue(package.exists(), 'Missing ready-to-run Windows package')
        with zipfile.ZipFile(package) as archive:
            binary = archive.read('ScreenPilot/ScreenPilotBridge.exe')
            self.assertEqual(binary[:2], b'MZ')
            for name in ('开始使用.txt', 'Network-Diagnostics.cmd', 'Network-Diagnostics.ps1',
                         'ThirdPartyNotices.txt'):
                self.assertEqual(archive.read('ScreenPilot/' + name),
                                 (Path('WindowsBridge') / name).read_bytes())
            guide = archive.read('ScreenPilot/开始使用.txt').decode('utf-8-sig')

        # Match Windows Explorer's file and product versions to the actual release.
        source = Path('WindowsBridge/ScreenPilotBridge.cs').read_text(encoding='utf-8')
        version = re.search(r'AssemblyVersion\("(\d+\.\d+\.\d+)\.(\d+)"\)', source)
        self.assertIsNotNone(version)
        self.assertEqual(version[1], VERSION)
        self.assertIn(version[1], guide.splitlines()[0])
        self.assertIn(f'AssemblyFileVersion("{version[1]}.{version[2]}")', source)
        major, minor, build = map(int, version[1].split('.'))
        expected = (major << 16 | minor, build << 16 | int(version[2]))
        # VS_FIXEDFILEINFO, signature followed by structure version 1.0.
        signature = struct.pack('<II', 0xFEEF04BD, 0x00010000)
        self.assertIn(signature, binary)
        offset = binary.index(signature) + len(signature)
        self.assertEqual(struct.unpack_from('<IIII', binary, offset), expected * 2)

    def test_bilingual_resources_and_launchers(self):
        names = set(SOURCE_FILES)
        self.assertTrue({'Localization.cs', 'Launcher.cmd'} <= names)
        root = Path('WindowsBridge')
        project = ElementTree.parse(root / 'ScreenPilotBridge.csproj')
        build = (root / 'Build-and-Run.cmd').read_text(encoding='utf-8')
        compiled = {node.get('Include') for node in project.findall('.//Compile')}
        self.assertIn('Localization.cs', compiled)
        for name in compiled:
            self.assertIn(name, names)
            self.assertIn(f'"%~dp0{name}"', build)
        for name in ('Build-and-Run', 'Collect-Diagnostics', 'Disable-Startup', 'Enable-Startup',
                     'Reconfigure', 'Show-Pairing-Code', 'Start-Local-Only'):
            self.assertIn('Launcher.cmd', (root / f'{name}.cmd').read_text(encoding='utf-8'))
        with zipfile.ZipFile('dist/ScreenPilot-Windows.zip') as archive:
            binary = archive.read('ScreenPilot/ScreenPilotBridge.exe')
            guide = archive.read('ScreenPilot/开始使用.txt').decode('utf-8-sig')
            for label in ('Pairing and settings', '配对与设置', '简体中文', 'English'):
                self.assertIn(label, guide)
            # Windows PowerShell 5.1 needs the BOM to recognize UTF-8 Chinese.
            report = archive.read('ScreenPilot/Network-Diagnostics.ps1')
            self.assertTrue(report.startswith(b'\xef\xbb\xbf'))
            self.assertIn('language.txt', report.decode('utf-8-sig'))

        # Verify both languages made it into the actual executable, including
        # status templates. Raw protocol data and OS-owned controls are separate.
        catalog = (root / 'Localization.cs').read_text(encoding='utf-8')
        pairs = re.findall(r'public static readonly Phrase (\w+)=new Phrase\("([^"]+)","([^"]+)"\);', catalog)
        self.assertEqual(len(pairs), catalog.count('public static readonly Phrase '))
        self.assertTrue({'App', 'PairTitle', 'UsbAuto', 'TrayPairing', 'TrayAbout', 'ExportFailure',
                         'StartupFailure', 'DdcError', 'DeviceStatus', 'SystemMode'} <= {p[0] for p in pairs})
        for key, zh, en in pairs:
            with self.subTest(key=key):
                self.assertRegex(zh, r'[\u3400-\u9fff]')
                self.assertNotRegex(en, r'[\u3400-\u9fff]')
                self.assertEqual(sorted(re.findall(r'{\d+}', zh)), sorted(re.findall(r'{\d+}', en)))
                for text in (zh, en):
                    self.assertTrue(text.replace(r'\n', '\n').encode('utf-16le') in binary,
                                    f'Missing packaged translation for {key}')


    def test_distribution_includes_only_public_sources_and_portable_help(self):
        # Local settings, reports and private mappings must never be swept into
        # the Windows source ZIP embedded in the Mac app.
        data = BytesIO()
        prefix = "ScreenPilot-WindowsBridge/"
        with zipfile.ZipFile(data, 'w') as archive:
            write_windows_bundle(archive, source=True)
        with zipfile.ZipFile(data) as source, zipfile.ZipFile('dist/ScreenPilot-Windows.zip') as binary:
            expected = set(SOURCE_FILES) | {"ScreenPilotBridge.exe", "README.md", "LICENSE"}
            if "ScreenPilot/ScreenPilotBridge.exe.config" in binary.namelist():
                expected.add("ScreenPilotBridge.exe.config")
            self.assertEqual(set(source.namelist()), {prefix + entry for entry in expected})
            self.assertEqual(source.read(prefix + 'ScreenPilotBridge.exe'), binary.read('ScreenPilot/ScreenPilotBridge.exe'))
            readme = source.read(prefix + 'README.md')
            self.assertEqual(readme, binary.read('ScreenPilot/README.md'))
            self.assertIn(f"/blob/v{VERSION}/docs/hardware-setup.md".encode(), readme)
            self.assertNotIn(b"docs/images/screen-tour.gif", readme)
            self.assertNotIn(b"](docs/", readme)


if __name__ == '__main__':
    unittest.main()
