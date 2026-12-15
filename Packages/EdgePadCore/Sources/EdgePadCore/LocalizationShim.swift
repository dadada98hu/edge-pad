#if !canImport(Darwin)
import Foundation

enum _LinuxBundleShim {
    static let module: Bundle? = nil
}

struct _LinuxLocalizationValue: ExpressibleByStringInterpolation, ExpressibleByStringLiteral {
    struct StringInterpolation: StringInterpolationProtocol {
        var output: String = ""

        init(literalCapacity: Int, interpolationCount: Int) {
            output.reserveCapacity(literalCapacity + interpolationCount * 8)
        }

        mutating func appendLiteral(_ literal: String) {
            output.append(literal)
        }

        mutating func appendInterpolation<T>(_ value: T) {
            output.append(String(describing: value))
        }
    }

    let resolved: String

    init(stringLiteral value: String) {
        self.resolved = value
    }

    init(stringInterpolation: StringInterpolation) {
        self.resolved = stringInterpolation.output
    }
}

extension String {
    init(localized key: StaticString, bundle: Bundle? = nil) {
        self = "\(key)"
    }

    init(localized value: _LinuxLocalizationValue, bundle: Bundle? = nil) {
        self = value.resolved
    }
}

extension Bundle {
    static var module: Bundle? { _LinuxBundleShim.module }
}
#endif
