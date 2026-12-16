import AppKit
import CoreText
import SwiftUI

enum ViperTypography {
    static let faces = ["Regular", "Medium", "Semibold", "Bold"]

    // The signed app and the Xcode UI host carry Fonts in Contents/Resources.
    // SwiftPM runs and tests use the package resource bundle instead.
    static let registered: Bool = {
        let bundle: Bundle
        #if SWIFT_PACKAGE
        bundle = Bundle.main.bundleURL.pathExtension == "app" ? .main : .module
        #else
        bundle = .main
        #endif
        for face in faces {
            let name = "Switzer-" + face
            if let url = bundle.url(forResource: name, withExtension: "otf", subdirectory: "Fonts") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        return faces.allSatisfy { NSFont(name: "Switzer-" + $0, size: 13) != nil }
    }()
}

extension Font {
    static func switzer(size: CGFloat, weight: Weight = .regular) -> Font {
        guard ViperTypography.registered else { return .system(size: size, weight: weight) }
        let face: String
        switch weight {
        case .bold, .heavy, .black: face = "Bold"
        case .semibold: face = "Semibold"
        case .medium: face = "Medium"
        default: face = "Regular"
        }
        return .custom("Switzer-" + face, fixedSize: size)
    }
}
