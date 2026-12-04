import Foundation

@main struct SafariRefererTest {
    static func main() throws {
        let url=CommandLine.arguments[1], ref=CommandLine.arguments[2], folder=CommandLine.arguments[3]
        let op=UUID()
        let request:[String:Any]=["url":url,"jobId":op.uuidString]
        if !url.hasSuffix(".mp4") {
            do {
                _=try handle(request.merging(["action":"probe"]){_,value in value},wake:false)
                throw Problem("401 bekleniyordu.")
            } catch let error as Problem where error.reason=="http401" {}
        }
        var context:[String:Any]=["url":url,"jobId":op.uuidString,"referer":ref]
        if CommandLine.arguments.count>4 {context["userAgent"]=CommandLine.arguments[4]}
        let result=try handle(context.merging(["action":"probe"]){_,value in value},wake:false)
        guard let formats=result["formats"] as? [[String:String]],let format=formats.first?["id"] else{
            throw Problem("Manifest çözümlemesi başarısız.")
        }
        if url.hasSuffix("/entry.m3u8"), !formats.contains(where:{$0["label"]=="270p"}) {
            throw Problem("Manifestteki 270p seçeneği bulunamadı.")
        }
        UserDefaults.standard.set(folder,forKey:"folder")
        let store=Store(root:support,integrate:false)
        DispatchQueue.global().async {
            _=try? handle(context.merging(["action":"enqueue","format":format,"title":"Safari medya testi"]){_,value in value},wake:false)
        }
        let end=Date().addingTimeInterval(35)
        while end>Date() {
            store.tick()
            if let job=store.jobs.first(where:{$0.id==op}) {
                if job.status=="Tamamlananlar" {return}
                if job.status=="Hata" || job.status=="Yarım Kaldı" {throw Problem(job.detail)}
            }
            RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        }
        throw Problem("İndirme kuyruğu zaman aşımı.")
    }
}
