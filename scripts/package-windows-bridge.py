#!/usr/bin/env python3
from zipfile import ZIP_DEFLATED, ZipFile
from package_support import ROOT, write_windows_bundle

package = ROOT / "dist/ScreenPilot-WindowsBridge.zip"
package.parent.mkdir(exist_ok=True)
with ZipFile(package, "w", ZIP_DEFLATED) as archive:
    write_windows_bundle(archive, source=True)
print(package)
