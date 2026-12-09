import Foundation

/// Launch arguments the app understands. UI tests boot the app with
/// `-uiTesting -fakeBackend -seed:returning` so there is no network and no real account.
/// `-fakeBackend` is honoured only in DEBUG builds (the fake backend isn't compiled into Release).
public struct LaunchOptions: Equatable, Sendable {
    public var uiTesting: Bool
    public var fakeBackend: Bool
    /// Fixture to seed the fake backend and local store with (e.g. "returning", "empty").
    public var seed: String?

    public init(uiTesting: Bool = false, fakeBackend: Bool = false, seed: String? = nil) {
        self.uiTesting = uiTesting
        self.fakeBackend = fakeBackend
        self.seed = seed
    }

    public init(arguments: [String]) {
        self.init()
        var i = 0
        while i < arguments.count {
            let arg = arguments[i]
            switch arg {
            case "-uiTesting": uiTesting = true
            case "-fakeBackend": fakeBackend = true
            case "-seed":
                if i + 1 < arguments.count, !arguments[i + 1].hasPrefix("-") {
                    seed = arguments[i + 1]
                    i += 1
                }
            default:
                if arg.hasPrefix("-seed:") { seed = String(arg.dropFirst("-seed:".count)) }
            }
            i += 1
        }
        if seed?.isEmpty == true { seed = nil }
    }

    public static let uiTestArguments = ["-uiTesting", "-fakeBackend", "-seed:returning"]
}
