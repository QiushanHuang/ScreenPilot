import AppKit
import DisplayCore

/// The currently visible desktop is authoritative for a software overlay.
/// A bridge lookup adds an identity for hardware commands only if unambiguous.
struct ScreenDescriptor {
    let id: CGDirectDisplayID
    let name: String
    let builtIn: Bool
    let frame: CGRect
    let isMain: Bool
    let detail: String

    @MainActor static func current() -> [ScreenDescriptor] {
        let main = CGMainDisplayID()
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            let id = number.uint32Value
            let laptop = CGDisplayIsBuiltin(id) != 0
            let mode = CGDisplayCopyDisplayMode(id)
            let rate = mode?.refreshRate ?? 0
            let detail =
                "\(mode?.pixelWidth ?? CGDisplayPixelsWide(id)) × \(mode?.pixelHeight ?? CGDisplayPixelsHigh(id))"
                + (rate > 0 ? " · \(Int(rate.rounded())) Hz" : "")
            return ScreenDescriptor(
                id: id, name: laptop ? "内置显示屏" : screen.localizedName,
                builtIn: laptop, frame: screen.frame, isMain: id == main, detail: detail)
        }
        .sorted {
            if $0.isMain != $1.isMain { return $0.isMain }
            if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
            if $0.frame.minY != $1.frame.minY { return $0.frame.minY > $1.frame.minY }
            return $0.id < $1.id
        }
    }

    @MainActor func model(
        number: Int, devices: [BridgeDevice], previous: [DisplayModel],
        defaults: UserDefaults?
    ) -> DisplayModel {
        let matching = devices.filter { $0.id == id }
        let key = matching.count == 1 ? matching[0].key : DeviceKey(id: id, uuid: "unmapped-\(id)", location: "")
        if let old = previous.first(where: {
            $0.key == key && $0.builtIn == builtIn && $0.systemName == name && $0.frame == frame
        }) {
            if old.number != number { old.number = number }
            if old.isMain != isMain { old.isMain = isMain }
            if old.detail != detail { old.detail = detail }
            old.probing = true
            old.isDisconnected = false
            return old
        }
        return DisplayModel(
            key: key, number: number, name: name, builtIn: builtIn, frame: frame, isMain: isMain,
            detail: detail, alias: defaults?.string(forKey: "name." + key.uuid + "|" + key.location) ?? "")
    }
}
