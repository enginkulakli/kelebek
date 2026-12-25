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
        for suffix in ["net","com"] {
            let link=try checked("https://www.threads."+suffix+"/@a/post/abc?x=y")
            precondition(ThreadsPost.code(link)=="abc")
        }
        let html=#"<script type="application/json">[{"code":"other","video_versions":[{"url":"https://x.fbcdn.net/other.mp4"}]},{"code":"abc","carousel_media":[{"video_versions":[{"width":120,"height":90,"url":"https://x.fbcdn.net/low.mp4"},{"width":1920,"height":1080,"url":"https://x.fbcdn.net/high.mp4"}]},{"video_versions":[{"url":"https://a.cdninstagram.com/next.mp4"}]}]}]</script>"#
        let preview=try ThreadsPost.videos(#"<meta property="og:video" content="https://x.fbcdn.net/a.mp4?x=1&amp;y=2"><video src="https://x.fbcdn.net/b.mp4">"#,"abc")
        precondition(preview.map{$0.absoluteString}==["https://x.fbcdn.net/a.mp4?x=1&y=2"])
        let urls=try ThreadsPost.videos(html,"abc")
        precondition(urls.map{$0.lastPathComponent}==["high.mp4","next.mp4"])
        let codecs=compatibleRows(["avc1.64001F","vp9","av01.0.01M.08","av1","none"].map{["vcodec":$0]})
        precondition(codecs.compactMap{$0["vcodec"] as? String}==["avc1.64001F","vp9","none"])
        let rows:[[String:Any]]=[
            ["url":"https://a.test/p.m3u8","format_id":"1080","height":1080,"acodec":"none"],
            ["url":"https://a.test/tr.m3u8","format_id":"tur","vcodec":"none"],
            ["url":"https://a.test/en.m3u8","format_id":"eng","vcodec":"none"]]
        let m=Info(title:"Test",formats:[],thumbnail:nil,tracks:rows.compactMap(PlaylistTrack.init))
        let common:[String:Any]=["video":"https://a.test/p.m3u8","height":1080,"turkish":true]
        let matched=m.handoff([common,common.merging(["audio":"https://a.test/tr.m3u8"]){_,n in n},common.merging(["audio":"https://a.test/missing"]){_,n in n}])
        precondition(matched==["1":"1080+tur"])
        print("HLS_EXACT_PAIR_OK")
        let id=UUID()
        _=store.command(id,"receiving")
        _=store.command(id,"receiving")
        _=store.command(id,"status",0.42)
        precondition(store.receiving.count==1 && store.receiving.first?.fraction==0.42)
        precondition(store.command(id,"pause")["status"] as? String=="Duraklatıldı")
        precondition(store.command(id,"resume")["status"] as? String=="Aktarılıyor")
        _=store.command(id,"interrupted")
        precondition(store.receiving.isEmpty && store.jobs.first?.status=="Kesildi")
        let queued=Job(url:"https://example.invalid/a.mp4",format:"best",quality:"MP4",title:"Test")
        store.jobs.append(queued)
        _=store.command(queued.id,"pause")
        precondition(store.command(queued.id,"cancel")["status"] as? String=="İptal edildi")
        print("SETTINGS_HISTORY_OK THREADS_CONTROL_OK")
        if ProcessInfo.processInfo.environment["GITHUB_ACTIONS"]=="true" {
            for page in ["https://www.threads.com/@djloversclub/post/DKP5-rFPSuL","https://www.threads.net/t/CuYrF4qpuJa/"] {
                do {
                    let info=try probe(checked(page))
                    guard let format=info.formats.first else{throw Problem("Video bulunamadı.")}
                    let live=Job(url:page,format:format.id,quality:format.label,title:"Threads test",autoContainer:true)
                    let out=try download(live,folder:root){_,_ in}
                    print("THREADS_LIVE_OK",page,out.bytes ?? 0,out.dimensions ?? "")
                } catch {print("THREADS_LIVE_UNVERIFIED",page,(error as? Problem)?.message ?? "Ağ hatası")}
            }
        }
    }
}
