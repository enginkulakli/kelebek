import AppKit
@main struct ManagementTests {
    static func wait(line:Int=#line,_ test:()->Bool)throws{
        let end=Date().addingTimeInterval(20)
        while !test() && Date()<end{RunLoop.current.run(until:Date().addingTimeInterval(0.03))}
        guard test() else{throw Problem("Beklenen indirme durumu oluşmadı (satır \(line)).")}
    }
    static func main()throws{
        let base=CommandLine.arguments[1],root=URL(fileURLWithPath:CommandLine.arguments[2]),dest=root.appendingPathComponent("dosyalar")
        UserDefaults.standard.set(dest.path,forKey:"folder");UserDefaults.standard.set(1,forKey:"limit")
        var store=Store(root:root,integrate:false)
        func job(_ endpoint:String)->Job{Job(url:base+"/"+endpoint+".mp4",format:"best",quality:"MP4",title:endpoint)}
        func current(_ j:Job)->Job{store.jobs.first{$0.id==j.id}!}
        func partial(_ j:Job)->Int{(try? workDirectory(j,dest).appendingPathComponent("veri").resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0}
        for code in ["403","404"] {
            do {
                _=try download(job(code),folder:dest){_,_ in}
                throw Problem("HTTP reddi yayımlandı.")
            } catch let problem as Problem where problem.reason=="http"+code && problem.message.contains("HTTP "+code) {}
        }
        let a=job("range"),b=job("queue")
        store.add(a);store.add(b)
        try wait{partial(a)>32768}
        precondition(current(b).status=="İndirme Kuyruğu")
        store.pause(a.id);try wait{current(a).status=="Duraklatıldı"}
        try wait{current(b).status=="Tamamlananlar"}
        let offset=partial(a);Thread.sleep(forTimeInterval:0.2);precondition(partial(a)==offset)
        // Recreate Store from disk, then run the persisted queue.
        store=Store(root:root,integrate:false);precondition(current(a).status=="Duraklatıldı")
        store.resume(a.id);try wait{current(b).status=="Tamamlananlar"}
        store.tick();try wait{current(a).status=="Tamamlananlar"}
        let out=try current(a).output!.verifiedURL()
        let actual=try Data(contentsOf:out)
        precondition(actual==Data(repeating:65,count:524288))
        var selected=[URL]();store.reveal(current(a)){selected=$0};precondition(selected==[out])
        let moved=dest.appendingPathComponent("tasindi.mp4");try FileManager.default.moveItem(at:out,to:moved)
        store.reveal(current(a)){_ in preconditionFailure()};precondition(store.warning.contains("taşınmış"))
        store.erase(a.id,files:false);precondition(FileManager.default.fileExists(atPath:moved.path))
        let finished=try current(b).output!.verifiedURL()
        store.erase(b.id,files:true);precondition(!FileManager.default.fileExists(atPath:finished.path))
        let foreign=job("foreign")
        store.add(foreign);try wait{current(foreign).status=="Tamamlananlar"}
        let f=try current(foreign).output!.verifiedURL()
        try fm.moveItem(at:f,to:dest.appendingPathComponent("korunan-orijinal.mp4"))
        try Data("başka dosya".utf8).write(to:f)
        store.erase(foreign.id,files:true)
        precondition(store.jobs.contains{$0.id==foreign.id} && fm.fileExists(atPath:f.path))
        store.erase(foreign.id,files:false)
        for files in [true,false]{
            let j=job(files ? "delete":"keep");store.add(j);try wait{partial(j)>32768}
            store.erase(j.id,files:files);try wait{!store.jobs.contains{$0.id==j.id}}
            precondition((partial(j)>0) != files)
        }
        let transient=job("transient");store.add(transient)
        try wait{current(transient).status=="Tamamlananlar"}
        let offline=job("disconnect");store.add(offline);try wait{current(offline).status=="Yarım Kaldı"}
        precondition(partial(offline)>0);store.resume(offline.id);try wait{current(offline).status=="Tamamlananlar"}
        let nr=job("norange");store.add(nr);try wait{partial(nr)>32768};store.pause(nr.id)
        try wait{current(nr).status=="Duraklatıldı"};let retained=partial(nr)
        store.resume(nr.id);try wait{current(nr).status=="Yarım Kaldı"}
        precondition(partial(nr)==retained && current(nr).detail.contains("Yeniden Başlat"))
        store.resume(nr.id,fresh:true);try wait{current(nr).status=="Tamamlananlar"}
        print("Duraklatma, oturumlar arası devam, Range, kullanıcı onaylı yeniden başlatma, etkin indirmeyi silme, kuyruk, dosya kimliği ve Finder seçimi geçti.")
    }
}
