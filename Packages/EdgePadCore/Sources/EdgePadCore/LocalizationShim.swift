#if !canImport(Darwin)
import Foundation

enum _LinuxBundleShim {
    static let module: Bundle? = nil
}

extension String {
    init(localized key: StaticString, bundle: Bundle? = nil) {
        self = "\(key)"
    }
}

extension Bundle {
    static var module: Bundle? { _LinuxBundleShim.module }
}
#endif
