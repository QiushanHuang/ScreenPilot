"""Common version, allowlist and small offline-friendly documentation for distributions."""
from pathlib import Path
import re
import sys
from urllib.parse import quote
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
VERSION = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
if not re.fullmatch(r"\d+\.\d+\.\d+", VERSION):
    raise ValueError("Invalid release version")
PUBLIC = "https://github.com/QiushanHuang/ScreenPilot"
WINDOWS = ROOT / "WindowsBridge"
EXE = WINDOWS / "bin/Release/net48/ScreenPilotBridge.exe"

# A local checkout may have configuration, logs or diagnostic files next to
# sources. Ship only known files, even for the copy embedded in the Mac app.
SOURCE_FILES = (
    "AboutPanel.cs", "Build-and-Run.cmd", "Collect-Diagnostics.cmd", "DesktopSetup.cs",
    "Disable-Startup.cmd", "Enable-Startup.cmd", "Launcher.cmd", "LocalControlPanel.cs", "Localization.cs",
    "Network-Diagnostics.cmd", "Network-Diagnostics.ps1", "Offline-USB-说明.md",
    "Reconfigure.cmd", "ScreenPilot.ico", "ScreenPilotBridge.cs", "ScreenPilotBridge.csproj",
    "Show-Pairing-Code.cmd", "Start-Local-Only.cmd", "ThirdPartyNotices.txt",
    "使用说明.md", "开始使用.txt",
)
READY_FILES = ("开始使用.txt", "Network-Diagnostics.cmd", "Network-Diagnostics.ps1", "ThirdPartyNotices.txt")


def portable_readme():
    """Keep the instructions offline. Point additional resources at this exact tag."""
    text = (ROOT / "README.md").read_text(encoding="utf-8")
    base = f"{PUBLIC}/blob/v{VERSION}/"

    def links(match):
        pairs = re.findall(r'<a href="([^"]+)"><img [^>]*alt="([^"]+)"[^>]*></a>', match[1])
        if pairs:
            return " · ".join(f"[{label}]({url})" for url, label in pairs)
        return "" if "<img" in match[1] else match[0]

    body = re.sub(r'<p align="center">(.*?)</p>', links, text, flags=re.DOTALL)
    body = re.sub(r'<h1 align="center">([^<]+)</h1>', r'# \1', body)
    body = re.sub(r"\]\(((?:docs/|Vendor/|WindowsBridge/|CONTRIBUT|LICENSE)[^)\n]*)\)",
                  lambda match: "](" + base + quote(match[1], safe="/#") + ")", body)
    if "<img" in body or f"{base}docs/hardware-setup.md" not in body:
        raise ValueError("The portable README is missing its documentation links")
    return re.sub(r"\n{3,}", "\n\n", body).rstrip() + "\n"


def check_build_paths(data, name):
    for prefix in ("/Users/", str(Path.home()) + "/"):
        if any(prefix.encode(codec) in data for codec in ("utf-8", "utf-16le")):
            raise ValueError(f"Developer path in distribution file: {name}")


def check_app(app):
    contents = app / "Contents"
    for relative in ("MacOS/ScreenPilot", "Resources/ConnectionGuard", "Resources/DisplayConnection",
                     "Resources/DisplayBridge"):
        check_build_paths((contents / relative).read_bytes(), relative)
    with ZipFile(contents / "Resources/WindowsBridge.zip") as z:
        for name in z.namelist():
            check_build_paths(z.read(name), name)


def write_windows_bundle(archive, *, source):
    prefix = "ScreenPilot-WindowsBridge/" if source else "ScreenPilot/"
    for name in SOURCE_FILES if source else READY_FILES:
        path = WINDOWS / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Expected a regular distribution file: {name}")
        archive.write(path, prefix + name)
    archive.writestr(prefix + "README.md", portable_readme())
    archive.write(ROOT / "LICENSE", prefix + "LICENSE")
    if not source or EXE.exists():
        if EXE.is_symlink() or EXE.read_bytes()[:2] != b"MZ":
            raise ValueError("Build ScreenPilotBridge.exe in Release mode before packaging")
        check_build_paths(EXE.read_bytes(), EXE.name)
        archive.write(EXE, prefix + EXE.name)
        config = EXE.with_suffix(".exe.config")
        if config.is_file() and not config.is_symlink():
            archive.write(config, prefix + config.name)


if __name__ == "__main__":
    if sys.argv[1] == "--check-app":
        check_app(Path(sys.argv[2]))
    else:
        Path(sys.argv[1]).write_text(portable_readme(), encoding="utf-8")
