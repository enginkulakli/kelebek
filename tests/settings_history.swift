import Foundation

@main struct SettingsHistory {
    static func main()throws {
        let root=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try mkdir(root);defer{try? fm.removeItem(at:root)}
        let state=root.appendingPathComponent("indirilenler.json")
        let bad=Data("corrupt".utf8)
        try bad.write(to:state)
        var store=Store(root:root,integrate:false)
        precondition(store.historyIssue != nil && store.browserIssues.isEmpty)
        var job=Job(url:"https://example.invalid/page",format:"best",quality:"720p · MP4",title:"Eski video")
        precondition(!store.add(job))
        let unchanged=try Data(contentsOf:state);precondition(unchanged==bad)
        let file=root.appendingPathComponent("Eski video.mp4")
        try Data([1,2,3]).write(to:file)
        job.status="Tamamlananlar";job.folderPath=root.path
        try JSONEncoder().encode([job]).write(to:state)
        store=Store(root:root,integrate:false)
        precondition(store.historyIssue==nil && store.jobs.count==1)
        var found=[URL]();store.reveal(store.jobs[0]){found=$0}
        precondition(found.map{$0.resolvingSymlinksInPath().path}==[file.resolvingSymlinksInPath().path], "Bulunan: \(found), hata: \(store.warning)")
        precondition(store.jobs[0].output==nil)
        try fm.removeItem(at:file)
        found=[];store.reveal(store.jobs[0]){found=$0}
        precondition(found.isEmpty && store.warning.contains("bulunamadı"))
        let blocked=root.appendingPathComponent("Mozilla")
        try Data().write(to:blocked)
        let issues=register(root:root,executable:URL(fileURLWithPath:"/Applications/Kelebek.app/Contents/MacOS/Kelebek"),chromiumID:"fixture")
        precondition(issues.count==1 && issues[0].contains("Firefox"))
        print("SETTINGS_HISTORY_OK")
    }
}
