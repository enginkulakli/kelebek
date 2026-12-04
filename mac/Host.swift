import Foundation
import CryptoKit
func extID() throws -> String {try String(contentsOf:resources.appendingPathComponent("extension-id.txt"),encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)}
let firefoxID="kelebek@kelebek.local"
func register(root:URL=support.deletingLastPathComponent(),executable:URL?=Bundle.main.executableURL,chromiumID:String?=nil) -> [String] {
    guard let executable=executable else{return ["Kelebek çalıştırılabilir dosyası bulunamadı."]}
    var issues=[String]()
    for (label,browser,firefox) in [("Chrome","Google/Chrome",false),("Edge","Microsoft Edge",false),("Firefox","Mozilla",true)] {
        do {
            let manifest:[String:Any]=["name":"tr.kelebek.indir","description":"Kelebek","path":executable.path,"type":"stdio",
                firefox ? "allowed_extensions":"allowed_origins":firefox ? [firefoxID]:["chrome-extension://"+(try (chromiumID ?? extID()))+"/"]]
            let dir=root.appendingPathComponent(browser+"/NativeMessagingHosts")
            try mkdir(dir)
            try JSONSerialization.data(withJSONObject:manifest).write(to:dir.appendingPathComponent("tr.kelebek.indir.json"),options:.atomic)
        }catch{logFailure("Tarayıcı bağlantısı "+label,error);issues.append(label+" bağlantısı yazılamadı. Klasör erişimini kontrol edin.")}
    }
    return issues
}
func persistedJob(_ id:UUID)throws -> Job? {
    let state=support.appendingPathComponent("indirilenler.json")
    guard fm.fileExists(atPath:state.path) else{return nil}
    return try JSONDecoder().decode([Job].self,from:Data(contentsOf:state)).first{$0.id==id}
}
func exact(_ n:Int)->Data? {
    var d=Data()
    while d.count<n {let part=FileHandle.standardInput.readData(ofLength:n-d.count);if part.isEmpty{return nil};d.append(part)}
    return d
}
func handle(_ m:[String:Any],wake:Bool=true)throws -> [String:Any] {
    if m["action"] as? String=="trace-state"{guard let bytes=try? Data(contentsOf:traceRoot.appendingPathComponent("session")) else{return ["enabled":false]}
        return ["enabled":true,"session":SHA256.hash(data:bytes).prefix(10).map{String(format:"%02x",$0)}.joined()]}
    if m["action"] as? String=="trace-open",traceEnabled(),let raw=m["jobId"] as? String,let op=UUID(uuidString:raw){
        try Data(op.uuidString.utf8).write(to:traceRoot.appendingPathComponent("report-request"),options:.atomic)
        if wake{_=try run("/usr/bin/open",[Bundle.main.bundleURL.path])}
        return ["ok":true]
    }
    if m["action"] as? String=="trace"{
        if traceEnabled(),let op=m["jobId"] as? String,UUID(uuidString:op) != nil,let events=m["events"] as? [[String:Any]]{
            _=try? traceCommand(["action":"record","op":op,"events":Array(events.prefix(72))])
        }
        return ["ok":true]
    }
    if m["action"] as? String=="status",let raw=m["jobId"] as? String,let id=UUID(uuidString:raw){
        guard let job=try persistedJob(id) else{return ["error":"Görev artık listede bulunmuyor."]}
        return ["jobId":id.uuidString,"status":job.status,"progress":job.fraction,"detail":job.detail]
    }
    let u=try checked(m["url"] as? String ?? "")
    let value=m["referer"] as? String
    let context=wake ? nil:SafariRequestContext(source:u,value:value,userAgent:m["userAgent"] as? String)
    var events=m["events"] as? [[String:Any]] ?? []
    if !wake {
        events.insert(["stage":"referer","result":"seen","observer":"nativeBridge","url":u.absoluteString,
                       "hasReferer":value != nil,"hasUserAgent":context?.userAgent != nil,"refererDecision":context != nil ? "accepted" : value == nil ? "notReceived":"rejected",
                       "componentCommit":Bundle.main.object(forInfoDictionaryKey:"KelebekGitCommit") as? String ?? "",
                       "componentVersion":packageVersion],at:0)
    }
    switch m["action"] as? String {
    case "probe":
        let info=try probe(u,operation:m["jobId"] as? String,events:events,context:context)
        if !info.sources.isEmpty{return ["sources":info.sources]}
        return ["title":info.title,"formats":info.formats.map{["id":$0.id,"label":$0.label]}]
    case "enqueue":
        let f=m["format"] as? String ?? ""
        guard validID(f) else{throw Problem("Geçersiz format.")}
        var job=Job(url:u.absoluteString,format:f,quality:String((m["quality"] as? String ?? f).prefix(150)),title:String((m["title"] as? String ?? u.lastPathComponent).prefix(200)))
        job.autoContainer=true
        if let raw=m["jobId"] as? String,let id=UUID(uuidString:raw){job.id=id}
        let trace=MediaTrace(job.id.uuidString,u.absoluteString)
        trace?.events=events
        trace?.add("queue","sent")
        var accepted=false
        defer{trace?.finish("queue",accepted ? nil:Problem("Kuyruk onayı alınamadı."))}
        if let previous=try persistedJob(job.id){accepted=true;return ["ok":true,"jobId":job.id.uuidString,"status":previous.status]}
        job.requestDeadline=Date().addingTimeInterval(7)
        try mkdir(inbox)
        let file=inbox.appendingPathComponent(job.id.uuidString+".json")
        if let context{SafariRequestContext.jobs.setObject(context,forKey:job.id as NSUUID)}
        try JSONEncoder().encode(job).write(to:file,options:.atomic)
        if wake{_=try run("/usr/bin/open",["-g",Bundle.main.bundleURL.path])}
        for _ in 0..<70 {
            if let existing=try persistedJob(job.id){accepted=true;return ["ok":true,"jobId":job.id.uuidString,"status":existing.status]}
            Thread.sleep(forTimeInterval:0.1)
        }
        throw Problem("Kelebek kuyruğu görevi onaylamadı. Açık Kelebek sürümünü kontrol edin ve yeniden deneyin.")
    default:throw Problem("Bilinmeyen işlem.")
    }
}
func nativeHost() {
    guard let h=exact(4) else{return}
    let n=h.enumerated().reduce(0){$0 | (Int($1.element)<<($1.offset*8))}
    guard n>0,n<=65536,let d=exact(n) else{return}
    let r:[String:Any]
    do {r=try handle((try JSONSerialization.jsonObject(with:d) as? [String:Any]) ?? [:])}
    catch {logFailure("Tarayıcı isteği",error);let message=(error as? Problem)?.message ?? "İstek tamamlanamadı.";r=["error":message,"reason":(error as? Problem)?.reason ?? "unknown","protected":message.contains(" DRM ")]}
    guard let data=try? JSONSerialization.data(withJSONObject:r) else{return}
    var size=UInt32(data.count).littleEndian
    FileHandle.standardOutput.write(Data(bytes:&size,count:4));FileHandle.standardOutput.write(data)
}
