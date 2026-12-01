import AppKit
if CommandLine.arguments.dropFirst().first == "--safari-status" {
    SafariStatus.report()
} else if let origin=CommandLine.arguments.dropFirst().first,origin.hasPrefix("chrome-extension://"){
    guard let id=try? extID(),origin=="chrome-extension://"+id+"/" else{exit(2)}
    nativeHost()
} else if CommandLine.arguments.count >= 3, CommandLine.arguments[2] == firefoxID {
    nativeHost()
}else{
    let app=NSApplication.shared
    let delegate=Delegate()
    app.setActivationPolicy(.regular);app.delegate=delegate;app.run()
}
