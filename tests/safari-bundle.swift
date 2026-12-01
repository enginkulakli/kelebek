import Foundation
import WebKit

@main struct SafariBundleTest {
    @MainActor static func main() async throws {
        guard #available(macOS 15.4, *) else { fatalError("WebKit manifest validation requires macOS 15.4.") }
        let path = CommandLine.arguments[1]
        guard let bundle = Bundle(path: path),
              let details = bundle.infoDictionary?["NSExtension"] as? [String: String],
              details["NSExtensionPrincipalClass"] == "KelebekSafari.SafariWebExtensionHandler" else {
            fatalError("Invalid Safari extension bundle or Swift principal class.")
        }
        let ext = try await WKWebExtension(appExtensionBundle: bundle)
        guard ext.manifestVersion == 2, ext.errors.isEmpty else {
            fatalError("WebKit manifest errors: \(ext.errors)")
        }
        print("WEBKIT_EXTENSION_BUNDLE_ACCEPTED MV\(ext.manifestVersion)")
    }
}
