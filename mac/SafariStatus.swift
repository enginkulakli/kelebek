import Foundation
import SafariServices
import AppKit

enum SafariStatus {
    static let identifier = "tr.kelebek.indir.Safari"
    static func query(_ done: @escaping (SFSafariExtensionState?, Error?) -> Void) {
        SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier: identifier, completionHandler: done)
    }
    static func report() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let timeout = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { _ in
            print("SAFARI_STATE_TIMEOUT")
            exit(2)
        }
        query { state, error in
            DispatchQueue.main.async {
                timeout.invalidate()
                if let state = state {
                    print(state.isEnabled ? "SAFARI_STATE_ENABLED" : "SAFARI_STATE_DISABLED")
                    exit(0)
                }
                if let e = error as NSError? {
                    print("SAFARI_STATE_UNAVAILABLE \(e.domain) \(e.code) \(e.localizedDescription)")
                } else {
                    print("SAFARI_STATE_UNAVAILABLE")
                }
                exit(3)
            }
        }
        app.run()
    }
}
