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
// Installed by the app only. Native messaging helpers keep their disk fallback.
var safariCommand: ((UUID,String,Double?) -> [String:Any])?
func handle(_ m:[String:Any],wake:Bool=true)throws -> [String:Any] {
    if !wake,let action=m["action"] as? String,["status","pause","resume","cancel"].contains(action),
       let raw=m["jobId"] as? String,let id=UUID(uuidString:raw),let command=safariCommand {
        if action=="status",let total=m["streamTotal"] as? Int64 {BrowserTransfers.shared.total(id,total)}
        let fraction=m["progress"] as? Double
        return DispatchQueue.main.sync { command(id,action,fraction) }
    }
    if !wake,let action=m["action"] as? String,action.hasPrefix("browser-hls-"),
       let raw=m["jobId"] as? String,let id=UUID(uuidString:raw){
        let reply=try BrowserTransfers.shared.handle(action,id,m)
        if action=="browser-hls-commit" || reply["committed"] as? Bool == true {
            // Do not hold the transfer lock while the main queue imports the job.
            for _ in 0..<40 {
                if try persistedJob(id) != nil {return reply}
                Thread.sleep(forTimeInterval:0.1)
            }
            throw Problem("Kelebek kuyruk kaydını henüz doğrulayamadı.",reason:"no-ack")
        }
        return reply
    }
    if m["action"] as? String=="trace-state"{guard let bytes=try? Data(contentsOf:traceRoot.appendingPathComponent("session")) else{return ["enabled":false]}
        return ["enabled":true,"session":SHA256.hash(data:bytes).prefix(10).map{String(format:"%02x",$0)}.joined()]}
    if m["action"] as? String=="trace-open",traceEnabled(),let raw=m["jobId"] as? String,let op=UUID(uuidString:raw){
        try Data(op.uuidString.utf8).write(to:traceRoot.appendingPathComponent("report-request"),options:.atomic)
        if wake{_=try run("/usr/bin/open",[Bundle.main.bundleURL.path])}
        return ["ok":true]
    }
    if m["action"] as? String=="trace"{
        if traceEnabled(),let op=m["jobId"] as? String,UUID(uuidString:op) != nil,let events=m["events"] as? [[String:Any]]{
            var request:[String:Any]=["action":"record","op":op,"events":Array(events.prefix(72))]
            if let session=m["traceSession"] as? String {request["session"]=session}
            return ["ok":try traceCommand(request) as? Bool == true]
        }
        return ["ok":false]
    }
    if m["action"] as? String=="status",let raw=m["jobId"] as? String,let id=UUID(uuidString:raw){
        guard let job=try persistedJob(id) else{return ["error":"Görev artık listede bulunmuyor."]}
        return ["jobId":id.uuidString,"status":job.status,"progress":job.fraction,"detail":job.detail]
    }
    let u=try checked(m["url"] as? String ?? "")
    let value=m["referer"] as? String
    let context=wake ? nil:SafariRequestContext(source:u,value:value,observedHLS:m["observedHLS"] as? Bool == true)
    var events=m["events"] as? [[String:Any]] ?? []
    if !wake {
        events.insert(["stage":"referer","result":"seen","observer":"nativeBridge","url":u.absoluteString,
                       "hasReferer":value != nil,"refererDecision":context != nil ? "accepted" : value == nil ? "notReceived":"rejected",
                       "componentCommit":Bundle.main.object(forInfoDictionaryKey:"KelebekGitCommit") as? String ?? "",
                       "componentVersion":packageVersion],at:0)
    }
    switch m["action"] as? String {
    case "probe":
        if !wake,m["checkAccess"] as? Bool==true{
            let options=mp4Options(u,m["playerOrigin"] as? String)
            if !options.isEmpty {
                let args=["-q","-g","-fsS","--max-time","10","--max-filesize","64","--proto","=https",
                          "--range","0-63","-D","-","-o","/dev/null"]+options+["--",u.absoluteString]
                if let response=try? run("/usr/bin/curl",args) {
                    let fields=headers(String(decoding:response,as:UTF8.self))
                    if fields["content-range"]?.lowercased().hasPrefix("bytes 0-63/")==true,
                       fields["content-type"]?.lowercased().split(separator:";").first=="video/mp4" {
                        return ["accessible":true,"usePlayerRoot":true]
                    }
                }
            }
            let result=try? run("/usr/bin/curl",["-q","-fsIL","--max-time","5","--proto","=http,https","--proto-redir","=http,https","--",u.absoluteString])
            let mime=result.map{String(decoding:$0,as:UTF8.self).lowercased().components(separatedBy:"http/").last ?? ""} ?? ""
            if direct(u),mime.contains("content-type: video/mp4"){return ["accessible":true]}
            // HEAD is often disabled and extensionless URLs need a MIME check.
            let args=["-q","-g","-fsS","--max-time","6","--max-filesize","1","--proto","=https",
                      "--range","0-0","-D","-","-o","/dev/null","--",u.absoluteString]
            let reply=(try? run("/usr/bin/curl",args)).map{String(decoding:$0,as:UTF8.self).lowercased()} ?? ""
            return ["accessible":reply.contains("content-range: bytes 0-0/") && reply.contains("content-type: video/mp4")]
        }
        let info=try probe(u,operation:m["jobId"] as? String,events:events,context:context)
        if !wake,let choices=m["renditions"] as? [[String:Any]] {return ["matches":info.handoff(choices)]}
        if !info.sources.isEmpty{return ["sources":info.sources]}
        return ["title":info.title,"formats":info.formats.map{["id":$0.id,"label":$0.label]}]
    case "enqueue":
        let f=m["format"] as? String ?? ""
        guard validID(f) else{throw Problem("Geçersiz format.")}
        var job=Job(url:u.absoluteString,format:f,quality:String((m["quality"] as? String ?? f).prefix(150)),title:String((m["title"] as? String ?? u.lastPathComponent).prefix(200)))
        job.autoContainer=true
        job.safariMP4 = !wake && m["safariMP4"] as? Bool==true && f=="best" && u.scheme=="https"
        if job.safariMP4==true,m["usePlayerRoot"] as? Bool==true {
            let origin=m["playerOrigin"] as? String
            guard !mp4Options(u,origin).isEmpty else{throw Problem("Oynatıcı değişti. Yeniden tarayın.")}
            job.mp4Origin=origin
        }
        job.expectsAudio=m["expectsAudio"] as? Bool
        if !wake, m["matchedHLS"] as? Bool==true,let height=m["height"] as? Int,(1...16384).contains(height) {
            job.matchedHLS=true;job.expectedHeight=height
            if let width=m["width"] as? Int,(1...32768).contains(width){job.expectedWidth=width}
            if let length=m["duration"] as? Double,length.isFinite,length>0 {job.expectedDuration=length}
        }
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

// Safari sends bounded chunks over the existing authenticated channel.
// Uncommitted transfers expire even if the browser disappears.
final class BrowserTransfers: @unchecked Sendable {
    static let shared=BrowserTransfers()
    private struct Transfer {
        let tracks:[String]
        let height:Int?
        let width:Int?
        let turkish:Bool
        let duration:Double?
        let expectsAudio:Bool
        let directMP4:Bool
        var origin:URL?
        var stream:SafariBlockStream?
        var totalBytes:Int64?
        var lastDigest:SHA256.Digest?
        var next=0, lastTrack=0
        var bytes=[Int](repeating:0,count:2)
        var updated=Date()
    }
    private let lock=NSLock()
    private var transfers=[UUID:Transfer]()
    // A cancelled request can arrive before its delayed begin on another connection.
    private var cancelled=[UUID:Date]()
    private var reaper:DispatchSourceTimer?
    private init(){
        let timer=DispatchSource.makeTimerSource(queue:.global(qos:.utility))
        timer.schedule(deadline:.now()+30,repeating:30)
        timer.setEventHandler { [weak self] in self?.expire() }
        timer.resume()
        reaper=timer
    }
    private func expire(){
        lock.lock();defer{lock.unlock()}
        expireLocked()
    }
    private func expireLocked(){
        cancelled=cancelled.filter{Date().timeIntervalSince($0.value)<300}
        for id in transfers.keys.filter({ Date().timeIntervalSince(transfers[$0]!.updated)>90 }){
            do {try discard(id)} catch {logFailure("Safari geçici dosya temizliği",error)}
        }
    }
    // Only unfinished transfers own their staging directory. Once the inbox file
    // exists, cleanup belongs exclusively to the desktop job.
    private func discard(_ id:UUID)throws {
        cancelled[id]=Date()
        guard let transfer=transfers[id] else{return}
        transfer.stream?.stop()
        let folder=browserTransferFolder(id)
        if fm.fileExists(atPath:folder.path){try fm.removeItem(at:folder)}
        transfers.removeValue(forKey:id)
        DispatchQueue.main.async { _=safariCommand?(id,"interrupted",nil) }
    }
    func total(_ id:UUID,_ value:Int64){
        lock.lock();defer{lock.unlock()}
        guard value>0,value<=8*1024*1024*1024,transfers[id]?.directMP4==true else{return}
        transfers[id]?.totalBytes=value
    }
    func heartbeat(_ id:UUID)->(Int64,Int64?)?{
        lock.lock();defer{lock.unlock()}
        transfers[id]?.updated=Date()
        return transfers[id].map{(Int64($0.bytes.reduce(0,+)),$0.totalBytes)}
    }
    private func accepted(_ id:UUID,requireCommit:Bool=false)throws -> Bool {
        let entry=inbox.appendingPathComponent(id.uuidString+".json")
        if fm.fileExists(atPath:entry.path){return true}
        guard let job=try persistedJob(id) else{return false}
        // Interrupted history rows reserve their UUID but never acknowledge a commit.
        return !requireCommit || job.browserTracks != nil
    }
    func handle(_ action:String,_ id:UUID,_ message:[String:Any]) throws -> [String:Any] {
        lock.lock();defer{lock.unlock()}
        let folder=browserTransferFolder(id)
        switch action {
        case "browser-hls-begin":
            // A retry may arrive between two reaper ticks. Reclaim only
            // expired transfers before checking capacity, never a live job.
            expireLocked()
            guard cancelled[id]==nil,transfers[id]==nil,!fm.fileExists(atPath:folder.path),
                  try !accepted(id) else {
                throw Problem("Bu Safari aktarımı zaten başlatılmış.",reason:"duplicate-job")
            }
            guard transfers.count<2 else{throw Problem("İki Safari aktarımı devam ediyor.",reason:"busy")}
            guard let tracks=message["tracks"] as? [String],(1...2).contains(tracks.count),
                  tracks.allSatisfy({["mp4","ts"].contains($0)}) else{
                throw Problem("Safari akış bilgisi geçersiz.",reason:"invalid-tracks")
            }
            do {
                try mkdir(folder)
                for (track,ext) in tracks.enumerated() {
                    guard fm.createFile(atPath:folder.appendingPathComponent("\(track)."+ext).path,contents:nil,
                                        attributes:[.posixPermissions:0o600]) else{
                        throw Problem("Safari geçici dosyası oluşturulamadı.",reason:"storage")
                    }
                }
            } catch {try? fm.removeItem(at:folder);throw error}
            let width=message["width"] as? Int
            let height=message["height"] as? Int
            let duration=message["duration"] as? Double
            guard (0...32768).contains(height ?? 0),(0...32768).contains(width ?? 0),(duration ?? 1)>0 else{
                try? fm.removeItem(at:folder)
                throw Problem("Akış süresi veya çözünürlüğü geçersiz.",reason:"invalid-tracks")
            }
            let directMP4=message["directMP4"] as? Bool == true
            if directMP4 && (tracks != ["mp4"] || duration == nil || (width ?? 0)<1 || (height ?? 0)<1) {
                try? fm.removeItem(at:folder)
                throw Problem("Safari MP4 bilgileri eksik.",reason:"invalid-tracks")
            }
            var transfer=Transfer(tracks:tracks,height:height,width:width,
                                  turkish:message["turkish"] as? Bool == true,duration:duration,
                                  expectsAudio:tracks.count==2 || message["expectsAudio"] as? Bool == true,directMP4:directMP4)
            var reply:[String:Any]=["ok":true,"jobId":id.uuidString,"replaySafe":true]
            if message["plan"] as? Bool == true {
                guard !directMP4,tracks==["mp4"],duration != nil,
                      let raw=message["playerOrigin"] as? String,let origin=try? checked(raw),
                      origin.scheme=="https",origin.path.isEmpty,origin.query==nil,origin.fragment==nil else{
                    try? fm.removeItem(at:folder);throw Problem("Oynatıcı adresi geçersiz.")
                }
                transfer.origin=origin
                reply["plan"]=true
            }
            if message["blockStream"] as? Bool == true,let stream=try? SafariBlockStream(job:id),
               let descriptor=stream.start() {
                transfer.stream=stream
                reply["blockStream"]=descriptor
            }
            transfers[id]=transfer
            DispatchQueue.main.async { _=safariCommand?(id,"receiving",nil) }
            return reply
        case "browser-hls-chunk":
            guard cancelled[id]==nil,var transfer=transfers[id] else{throw Problem("Safari aktarımı artık etkin değil.",reason:"missing-job")}
            guard let track=message["track"] as? Int,transfer.tracks.indices.contains(track),
                  track>=transfer.lastTrack,let index=message["index"] as? Int,index>=0 else{
                throw Problem("Safari blok sırası geçersiz.",reason:"out-of-order")
            }
            var payload=message["bytes"] as? Data
            if let encoded=message["data"] as? String,encoded.utf8.count<=87400 {
                payload=Data(base64Encoded:encoded)
            }
            guard let data=payload,(1...65536).contains(data.count) else{
                throw Problem("Safari bloğu okunamadı.",reason:"invalid-block")
            }
            // Only the last unacknowledged block may be repeated, byte for byte.
            let digest=SHA256.hash(data:data)
            if index==transfer.next-1,track==transfer.lastTrack,digest==transfer.lastDigest {
                return ["ok":true,"jobId":id.uuidString,"index":index]
            }
            guard index==transfer.next else{
                throw Problem("Safari blok sırası geçersiz.",reason:"out-of-order")
            }
            let limit:Int = transfer.origin==nil ? 8_589_934_592 : 8_388_608
            let written:Int = transfer.bytes.reduce(0,+)
            guard data.count <= limit-written else{
                throw Problem("Safari aktarımı boyut sınırına ulaştı.",reason:"size-limit")
            }
            let file=try FileHandle(forWritingTo:folder.appendingPathComponent("\(track)."+transfer.tracks[track]))
            defer{try? file.close()}
            let offset=try file.seekToEnd()
            guard offset==UInt64(transfer.bytes[track]) else{
                throw Problem("Safari geçici dosyasının boyutu değişti.",reason:"storage")
            }
            do {try file.write(contentsOf:data)}
            catch {try? file.truncate(atOffset:offset);throw error}
            transfer.lastDigest=digest
            transfer.bytes[track]+=data.count;transfer.next+=1;transfer.lastTrack=track;transfer.updated=Date()
            transfers[id]=transfer
        case "browser-hls-abort":
            if transfers[id]==nil,try accepted(id,requireCommit:true) {
                return ["ok":true,"jobId":id.uuidString,"committed":true]
            }
            try discard(id)
        case "browser-hls-commit":
            if transfers[id]==nil,try accepted(id,requireCommit:true) {
                return ["ok":true,"jobId":id.uuidString,"committed":true]
            }
            guard cancelled[id]==nil,let transfer=transfers[id],message["index"] as? Int==transfer.next,
                  transfer.tracks.indices.allSatisfy({transfer.bytes[$0]>0}) else{
                throw Problem("Safari aktarımı eksik.",reason:"incomplete")
            }
            let quality=transfer.height.flatMap{$0>0 ? "\($0)p" : nil} ?? "Safari HLS"
            var job=Job(id:id,url:"",format:transfer.directMP4 ? "browser-mp4":"browser-hls",quality:quality,title:"Safari videosu")
            job.browserTracks=transfer.tracks
            job.expectedWidth=transfer.width
            job.turkishAudio=transfer.turkish
            job.expectedHeight=transfer.height
            job.expectedDuration=transfer.duration
            job.expectsAudio=transfer.expectsAudio
            job.browserBytes=Array(transfer.bytes.prefix(transfer.tracks.count))
            if let origin=transfer.origin {
                let temp=folder.appendingPathComponent("0.mp4"),manifest=folder.appendingPathComponent("0")
                if !fm.fileExists(atPath:manifest.path){try fm.moveItem(at:temp,to:manifest)}
                let plan=try HLSPlan.read(folder,origin:origin)
                job.hlsOrigin=origin
                job.browserTracks=plan.tracks.map{$0.ts ? "ts":"mp4"}
                job.browserBytes=nil
                job.detail="Kelebek devraldı. Safari kapatılabilir."
            }
            try mkdir(inbox)
            try JSONEncoder().encode(job).write(to:inbox.appendingPathComponent(id.uuidString+".json"),options:.atomic)
            transfer.stream?.stop()
            transfers.removeValue(forKey:id)
        default:throw Problem("Geçersiz Safari aktarım işlemi.")
        }
        var reply:[String:Any]=["ok":true,"jobId":id.uuidString]
        if action=="browser-hls-chunk"{reply["index"]=message["index"]}
        return reply
    }
}
