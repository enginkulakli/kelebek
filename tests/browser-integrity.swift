import Foundation

@main struct BrowserIntegrity {
    static func main() throws {
        guard let home=ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              support.path.hasPrefix(home+"/") else{exit(2)}
        let root=URL(fileURLWithPath:home), dest=root.appendingPathComponent("out")
        UserDefaults.standard.register(defaults:["folder":dest.path,"sound":"Sessiz","startSound":"Sessiz","notify":false])
        func job(_ input:String,height:Int=720,audio:Bool=true,format:String="browser-hls") throws -> Job {
            var j=Job(url:"",format:format,quality:"\(height)p",title:"Kontrol")
            j.folderPath=dest.path
            j.expectedHeight=height
            j.expectedDuration=4
            j.expectsAudio=audio
            j.browserTracks=["mp4"]
            let folder=browserTransferFolder(j.id)
            try mkdir(folder)
            let file=folder.appendingPathComponent("0.mp4")
            try fm.copyItem(at:root.appendingPathComponent(input+".mp4"),to:file)
            j.browserBytes=[try file.resourceValues(forKeys:[.fileSizeKey]).fileSize!]
            return j
        }
        func reject(_ j:Job,_ reason:String)throws {
            do {
                _=try download(j,folder:dest){_,_ in}
                throw Problem("Geçersiz medya yayımlandı.")
            } catch let error as Problem where error.reason==reason {}
            precondition(fm.fileExists(atPath:browserTransferFolder(j.id).path))
            try eraseFiles(j)
            try removeBrowserInputs(j)
        }
        try reject(job("normal",height:1080),"format")
        try reject(job("silent"),"partial")
        try reject(job("short"),"partial")
        try reject(job("short-audio"),"partial")
        var wrongWidth=try job("normal")
        wrongWidth.expectedWidth=960
        try reject(wrongWidth,"format")
        try reject(job("wide",height:1080),"format")
        var lower=try job("normal",height:1080)
        lower.expectedWidth=1920
        try reject(lower,"format")
        func splitJob(_ name:String)throws ->Job {
            var split=try job("wide",height:1080)
            split.expectedWidth=1920
            split.browserTracks=["mp4","mp4"]
            split.turkishAudio=true
            let file=browserTransferFolder(split.id).appendingPathComponent("1.mp4")
            try fm.copyItem(at:root.appendingPathComponent(name+".mp4"),to:file)
            split.browserBytes?.append(try file.resourceValues(forKeys:[.fileSizeKey]).fileSize!)
            return split
        }
        for name in ["extra","late","wrong","right","too-long"] {
            try reject(splitJob(name),name=="wrong" ? "format" : "partial")
            print("SAFARI_REJECTED",name)
        }
        var damaged=try job("normal")
        damaged.browserBytes=[1]
        try reject(damaged,"partial")
        precondition(((try? fm.contentsOfDirectory(atPath:dest.path)) ?? []).isEmpty)

        precondition(matchesDisplayWidth(854,853,"1280:1281"))
        precondition(!matchesDisplayWidth(854,853,"1:1"))
        precondition(!matchesDisplayWidth(854,853,"1:0"))
        precondition(!matchesDisplayWidth(854,853,"N/A"))
        var edited=try job("edited",height:480,format:"browser-mp4")
        edited.expectedWidth=853
        let restored=try download(edited,folder:dest){_,_ in}
        precondition(restored.dimensions=="854×480")
        try removeBrowserInputs(edited)
        print("SAFARI_MP4_DISPLAY_WIDTH_AND_GAPS_OK")
        let wide=try splitJob("padding")
        let cinema=try download(wide,folder:dest){_,_ in}
        guard cinema.dimensions=="1920×800",let tail=cinema.quietTail,tail>24,tail<25 else{
            throw Problem("Geniş görüntü veya sessiz son bölüm korunamadı.")
        }
        try removeBrowserInputs(wide)
        print("SAFARI_WIDE_QUIET_TAIL_OK")
        let fallback=try job("normal")
        let work=try partialDirectory(fallback,dest,create:true)!
        try mkdir(work.appendingPathComponent("video.kelebek.mkv"))
        let mp4=try download(fallback,folder:dest){_,_ in}
        let actual=try mp4.verifiedURL()
        precondition(actual.pathExtension=="mp4")
        try removeBrowserInputs(fallback)
        let silent=try job("silent",audio:false)
        _=try download(silent,folder:dest){_,_ in}
        try removeBrowserInputs(silent)

        let task=try job("high",height:1080)
        let control=TransferControl()
        do {
            _=try download(task,folder:dest,control:control){_,detail in
                if detail.contains("doğrulanıyor"){control.stop()}
            }
            throw Problem("Doğrulama iptali uygulanmadı.")
        } catch is Paused {}
        precondition(hasPartialTransfer(task,dest))
        var paused=task
        paused.status="Duraklatıldı"
        let store=Store(root:support,integrate:false)
        precondition(store.add(paused))
        let reopened=Store(root:support,integrate:false)
        reopened.resume(task.id)
        let deadline=Date().addingTimeInterval(30)
        while !reopened.active.isEmpty && Date()<deadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        }
        guard let finished=reopened.jobs.first,finished.status=="Tamamlananlar",finished.output != nil else{
            throw Problem("Yeniden açılan iş tamamlanamadı.")
        }
        precondition(!fm.fileExists(atPath:browserTransferFolder(task.id).path))
        print("SAFARI_INTEGRITY_PAUSE_RESUME_MP4_OK")
    }
}
