import DisplayCore
import Foundation

/// Store the two renderings of a status, not a reference to an operation.
/// Switching language does not repeat an I/O request or translate user text.
struct InterfaceMessage: Equatable, ExpressibleByStringLiteral {
    let english: String
    let chinese: String
    var text: String { L(english, chinese) }

    init(_ english: String, _ chinese: String) {
        self.english = english
        self.chinese = chinese
    }
    init(literal: String) { self.init(literal, literal) }
    init(stringLiteral value: String) { self.init(literal: value) }
    init(error: Error) {
        if let display = error as? HardwareFailure {
            self.init(display.english, display.chinese)
        } else if let bridge = error as? BridgeFailure {
            self.init(bridge.english, bridge.chinese)
        } else {
            self.init(literal: error.localizedDescription)
        }
    }

    static func + (a: Self, b: Self) -> Self { Self(a.english + b.english, a.chinese + b.chinese) }
}
