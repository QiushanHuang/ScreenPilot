import AppKit
import DisplayCore
import SwiftUI

/// Menu items keep their native target-action lifecycle. Only the expensive
/// slider views can be reused, at most one opening's worth for a short time.
@MainActor final class MenuCardPool {
    private struct Card {
        let group: SliderGroup
        let channels: [ControlChannel]
        let view: NSView
    }

    private var cards: [Card] = []
    // Only fixed, app-owned symbol names reach this cache.
    private var symbols: [String: NSImage] = [:]
    func symbol(_ name: String) -> NSImage? {
        if let image = symbols[name] { return image }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        symbols[name] = image
        return image
    }
    private var expiry: Task<Void, Never>?
    private let lifetime: Duration
    private weak var menu: NSMenu?
    var retainedCount: Int { cards.count }
    var observingCount: Int { cards.count { $0.group.isObserving } }

    init(lifetime: Duration = .seconds(3)) { self.lifetime = lifetime }

    func populate(_ menu: NSMenu, store: DisplayStore, groups: [[DisplayModel]]) {
        expiry?.cancel()
        expiry = nil
        if self.menu !== menu { discard() }
        self.menu = menu
        let previous = cards
        cards.removeAll(keepingCapacity: true)
        for ds in groups where !ds.isEmpty {
            let channels =
                ds.count == 1
                ? ds[0].menuChannels(store.controls)
                : [.brightness, .volume, .contrast].filter { channel in
                    ds.contains { store.controls.visible(channel, apple: $0.appleControl) && $0.available(channel) }
                }
            let card: Card
            if let cached = previous.first(where: {
                $0.channels == channels && !$0.group.isTracking && $0.group.generation == store.generation
                    && $0.group.displays.elementsEqual(ds, by: { $0 === $1 })
            }) {
                card = cached
                card.group.observe(store)
            } else {
                let group = SliderGroup(ds, store: store)
                let height = MenuSliders.height(channels.count)
                let host = NSHostingView(
                    rootView: MenuSliders(store: store, group: group, channels: channels)
                        .frame(width: 312, height: height))
                host.sizingOptions = []
                host.frame.size = NSSize(width: 312, height: height)
                card = Card(group: group, channels: channels, view: host)
            }
            let item = NSMenuItem(
                title: ds.count > 1 ? L("All Displays", "全部显示器") : ds[0].title, action: nil, keyEquivalent: "")
            item.view = card.view
            menu.addItem(item)
            cards.append(card)
        }
    }

    func close(_ menu: NSMenu) {
        for item in menu.items where item.view != nil { item.view = nil }
        guard self.menu === menu else { return }
        for card in cards { card.group.suspend() }
        // A cancelled gesture can leave a draft in the view. Its final live
        // brightness submission belongs to the store, not the discarded view.
        cards.removeAll { $0.group.isTracking }
        if cards.count > 6 { discard() }
        guard !cards.isEmpty else { return }
        expiry?.cancel()
        expiry = Task { [weak self, lifetime] in
            do { try await Task.sleep(for: lifetime) } catch { return }
            guard !Task.isCancelled else { return }
            self?.discard()
        }
    }

    func discard() {
        expiry?.cancel()
        expiry = nil
        cards.removeAll()
        menu = nil
    }
}
