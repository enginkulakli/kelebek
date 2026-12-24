import Foundation

@main struct BrowserFixtureHost {
    static func main() throws {
        guard let home=ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              support.path.hasPrefix(home+"/") else{exit(2)}
        UserDefaults.standard.register(defaults:["folder":CommandLine.arguments[1],
                                                "startSound":"Sessiz","sound":"Sessiz","notify":false])
        let bridge=try SafariBridge(secret:CommandLine.arguments[2])
        bridge.start(ready:{},failed:{_ in exit(3)})
        let store=Store(root:support,integrate:false)
        safariCommand={ id,action,progress in store.command(id,action,progress) }
        let timer=Timer.scheduledTimer(withTimeInterval:0.15,repeats:true){_ in store.tick()}
        withExtendedLifetime((timer,bridge,store)){RunLoop.main.run()}
    }
}
