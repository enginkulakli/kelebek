import Foundation
import CryptoKit

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
let fm = FileManager.default
let resources = Bundle.main.resourceURL!
let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Kelebek")
let inbox = support.appendingPathComponent("Gelen")
struct Format: Codable, Hashable { let id, label: String }
struct Job: Codable, Identifiable {
    var id = UUID()
    let url, format, quality: String
    var title: String
    var thumbnail: String?
    var status = "İndirme Kuyruğu"
    var detail = ""
    var folderPath:String?
    var output:SavedFile?
    var fraction = 0.0
}
func checked(_ s:String) throws -> URL {
    guard s.utf8.count <= 16384, let u=URL(string:s), ["http","https"].contains(u.scheme?.lowercased() ?? ""), u.host != nil, u.user == nil, u.password == nil else { throw Problem("Geçerli bir HTTP veya HTTPS bağlantısı girin.") }
    return u
}
func mkdir(_ u:URL) throws {try fm.createDirectory(at:u,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
func run(_ path:String,_ args:[String]) throws -> Data {
    let p=Process(), pipe=Pipe()
    p.executableURL=URL(fileURLWithPath:path); p.arguments=args; p.standardOutput=pipe; p.standardError=FileHandle.nullDevice
    try p.run()
    let data=pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus==0 else {throw Problem("Kaynağa erişilemedi. Bağlantı süresi dolmuş veya içerik korumalı olabilir.")}
    return data
}
let version="2026.11.23"
let digest="57654854886d0398a798895aadf5173e2749fbb5e249b9f3728022ab376e11fb"
func engine() throws -> String {
    let file=support.appendingPathComponent("yt-dlp-"+version)
    if fm.isExecutableFile(atPath:file.path) {return file.path}
    try mkdir(support)
    let tmp=support.appendingPathComponent(UUID().uuidString)
    defer {try? fm.removeItem(at:tmp)}
    do {
        _=try run("/usr/bin/curl",["--fail","--location","--silent","--proto","=https","--proto-redir","=https","--max-time","240","-o",tmp.path,"https://github.com/yt-dlp/yt-dlp/releases/download/"+version+"/yt-dlp_macos"])
        let hash=SHA256.hash(data:try Data(contentsOf:tmp,options:.mappedIfSafe)).map{String(format:"%02x",$0)}.joined()
        guard hash==digest else {throw Problem("Motor dosyası doğrulanamadı.")}
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:tmp.path)
        do {try fm.moveItem(at:tmp,to:file)} catch {if !fm.isExecutableFile(atPath:file.path){throw error}}
    } catch {throw Problem("İndirme motoru kurulamadı. İlk kullanım için GitHub bağlantısını kontrol edin.")}
    return file.path
}
func ffmpeg()->String? {["/opt/homebrew/bin/ffmpeg","/usr/local/bin/ffmpeg"].first{fm.isExecutableFile(atPath:$0)}}
let common=["--ignore-config","--no-playlist","--no-warnings","--socket-timeout","20","--retries","2"]
func direct(_ u:URL)->Bool {["mp4","webm"].contains(u.pathExtension.lowercased())}
func validID(_ s:String)->Bool {s.range(of:#"\A[A-Za-z0-9_.-]{1,100}(\+[A-Za-z0-9_.-]{1,100})?\z"#,options:.regularExpression) != nil}
struct Info {let title:String;let formats:[Format];let thumbnail:String?}
func probe(_ u:URL)throws ->Info {
    if direct(u){return Info(title:u.deletingPathExtension().lastPathComponent,formats:[Format(id:"best",label:"Özgün · "+u.pathExtension.uppercased())],thumbnail:nil)}
    let data=try run(try engine(),common+["--dump-single-json","--",u.absoluteString])
    guard let item=try JSONSerialization.jsonObject(with:data) as? [String:Any],item["has_drm"] as? Bool != true else {throw Problem("Video korumalı veya okunamıyor.")}
    let rows=(item["formats"] as? [[String:Any]] ?? []).filter{($0["has_drm"] as? Bool) != true}
    let audio=rows.last{($0["vcodec"] as? String)=="none" && ($0["acodec"] as? String) != "none"}?["format_id"] as? String
    let merger=ffmpeg()
    let formats=rows.reversed().compactMap{r -> Format? in
        guard var id=r["format_id"] as? String,validID(id), (r["vcodec"] as? String) != "none" else{return nil}
        if r["acodec"] as? String=="none",let audio=audio {guard merger != nil,validID(audio) else{return nil};id+="+"+audio}
        let h=(r["height"] as? Int).map{String($0)+"p"} ?? "Özgün"
        return Format(id:id,label:h+" · "+((r["ext"] as? String) ?? "video").uppercased()+" · "+id)
    }
    guard !formats.isEmpty else{throw Problem("İndirilebilir format bulunamadı. İçerik korumalı olabilir veya FFmpeg gerekebilir.")}
    return Info(title:item["title"] as? String ?? "Video",formats:formats,thumbnail:item["thumbnail"] as? String)
}
func filename(_ s:String)->String {
    let name=s.components(separatedBy:CharacterSet(charactersIn:"/:\\%").union(.controlCharacters)).joined(separator:"_").trimmingCharacters(in:CharacterSet(charactersIn:". "))
    return name.isEmpty ? "Video" : String(name.prefix(90))
}
struct SavedFile:Codable {
    let path:String
    let device,inode:UInt64
    let created:Date?
    init(_ url:URL)throws {
        let attrs=try fm.attributesOfItem(atPath:url.path)
        guard let d=attrs[.systemNumber] as? NSNumber,let i=attrs[.systemFileNumber] as? NSNumber else{throw Problem("Dosya kimliği okunamadı.")}
        path=url.path;device=d.uint64Value;inode=i.uint64Value;created=attrs[.creationDate] as? Date
    }
    func verifiedURL()throws -> URL {
        guard fm.fileExists(atPath:path) else{throw Problem("Dosya taşınmış veya silinmiş.")}
        let url=URL(fileURLWithPath:path), actual=try SavedFile(url)
        guard actual.device==device, actual.inode==inode, created==nil || actual.created==created else{throw Problem("Bu konumdaki dosya değiştirilmiş.")}
        return url
    }
}
struct Paused:Error {}
final class TransferControl {
    private let lock=NSLock()
    private var stopped=false
    private var process:Process?
    func check()throws {lock.lock();defer{lock.unlock()};if stopped{throw Paused()}}
    func start(_ p:Process)throws {
        lock.lock();defer{lock.unlock()};if stopped{throw Paused()}
        try p.run();process=p
    }
    func stop(){
        lock.lock();defer{lock.unlock()};stopped=true
        guard let p=process,p.isRunning else{return}
        let pid=p.processIdentifier
        if getpgid(pid)==pid{kill(-pid,SIGTERM)}else{p.terminate()}
    }
}
func workDirectory(_ job:Job,_ folder:URL)->URL{folder.appendingPathComponent(".kelebek-"+job.id.uuidString)}
func partialDirectory(_ job:Job,_ folder:URL,create:Bool)throws -> URL? {
    let dir=workDirectory(job,folder), marker=dir.appendingPathComponent(".sahip")
    if !fm.fileExists(atPath:dir.path){
        if !create{return nil}
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        try Data(job.id.uuidString.utf8).write(to:marker,options:.atomic)
    }
    guard try dir.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true,
          (try? String(contentsOf:marker,encoding:.utf8))==job.id.uuidString else{throw Problem("Kısmi dosya klasörü doğrulanamadı.")}
    return dir
}
final class TransferLease {
    let file:FileHandle
    deinit {try? file.close()}
    init(_ dir:URL)throws {
        let fd=open(dir.appendingPathComponent(".kilit").path,O_CREAT|O_RDWR|O_NOFOLLOW,0o600)
        guard fd>=0 else{throw Problem("Kısmi dosyaya erişilemiyor.")}
        guard flock(fd,LOCK_EX|LOCK_NB)==0 else{close(fd);throw Problem("Önceki indirme işlemi hâlâ bu dosyayı kullanıyor.")}
        file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    }
}
private func cleanWork(_ dir:URL)throws {
    let allowed:Set<String>=[".sahip",".kilit","veri","yanit","dogrulama","aralik-yaniti"]
    let entries=try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.isDirectoryKey,.isSymbolicLinkKey])
    guard try entries.allSatisfy({u in
        let a=try u.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        return a.isDirectory != true && a.isSymbolicLink != true && (allowed.contains(u.lastPathComponent) || u.lastPathComponent.hasPrefix("video."))
    }) else {throw Problem("Çalışma klasöründe tanınmayan dosya var. Klasör korundu.")}
    try fm.removeItem(at:dir)
}
func eraseFiles(_ job:Job)throws {
    if let out=job.output,fm.fileExists(atPath:out.path){try fm.removeItem(at:out.verifiedURL())}
    if let path=job.folderPath,let dir=try partialDirectory(job,URL(fileURLWithPath:path),create:false){let lease=try TransferLease(dir);try withExtendedLifetime(lease){try cleanWork(dir)}}
}
private func headers(_ text:String)->[String:String]{
    var result=[String:String]()
    for line in text.components(separatedBy:.newlines){
        if line.hasPrefix("HTTP/"){result.removeAll();continue}
        let parts=line.split(separator:":",maxSplits:1)
        if parts.count==2{result[parts[0].lowercased()]=String(parts[1]).trimmingCharacters(in:.whitespaces)}
    }
    return result
}
private func validator(_ h:[String:String])->String? {
    if let e=h["etag"],e.hasPrefix("\""){return e}
    return h["last-modified"]
}
private func checkExtractorResume(_ work:URL, _ url:URL, _ format:String)throws {
    let files=try fm.contentsOfDirectory(at:work,includingPropertiesForKeys:nil)
    let partials=files.filter{$0.pathExtension=="part"}
    guard !partials.isEmpty,!files.contains(where:{$0.pathExtension=="ytdl"}) else{return}
    let data=try run(try engine(),common+["-J","-f",format,"--",url.absoluteString])
    guard let info=try JSONSerialization.jsonObject(with:data) as? [String:Any] else{throw Problem("Kaynak doğrulanamadı.")}
    let formats=info["requested_formats"] as? [[String:Any]] ?? [info]
    for part in partials {
        let size=try part.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        if size==0{continue}
        let begin=max(0,size-4096),reason=Problem("Kaynak kısmi dosyayı doğrulamadı. Yeniden Başlat seçeneğini kullanın.")
        let matches=formats.filter{formats.count==1 || part.lastPathComponent.contains(".f"+($0["format_id"] as? String ?? "")+".")}
        guard matches.count==1,let media=matches[0]["url"] as? String,let link=try? checked(media) else{throw reason}
        let response=work.appendingPathComponent("aralik-yaniti")
        var args=["-fsSL","--proto","=http,https","--proto-redir","=http,https","--max-time","20","--max-filesize","4096","-D",response.path,"-r","\(begin)-\(size-1)"]
        for (k,v) in matches[0]["http_headers"] as? [String:String] ?? [:] where !k.contains("\n") && !v.contains("\n") && !v.contains("\r"){args+=["-H",k+": "+v]}
        guard let tail=try? run("/usr/bin/curl",args+["--",link.absoluteString]),
              let raw=try? String(contentsOf:response,encoding:.isoLatin1),
              headers(raw)["content-range"]?.lowercased().hasPrefix("bytes \(begin)-\(size-1)/")==true else{throw reason}
        let file=try FileHandle(forReadingFrom:part);defer{try? file.close()}
        try file.seek(toOffset:UInt64(begin))
        guard tail==file.readDataToEndOfFile() else{throw reason}
    }
}
@discardableResult
func download(_ job:Job,folder:URL,control:TransferControl=TransferControl(),progress:@escaping(Double,String)->Void)throws -> SavedFile {
    let u=try checked(job.url)
    guard validID(job.format) else{throw Problem("Kalite seçimi geçersiz.")}
    try mkdir(folder)
    guard let work=try partialDirectory(job,folder,create:true) else{throw Problem("Çalışma klasörü oluşturulamadı.")}
    let lease=try TransferLease(work)
    defer {withExtendedLifetime(lease){}}
    let name=filename(job.title)
    let output:URL
    if direct(u) {
        let tmp=work.appendingPathComponent("veri"), headFile=work.appendingPathComponent("yanit")
        let meta=work.appendingPathComponent("dogrulama")
        let prior=(try? String(contentsOf:meta,encoding:.utf8)) ?? validator(headers((try? String(contentsOf:headFile,encoding:.isoLatin1)) ?? ""))
        let h=try? run("/usr/bin/curl",["-fsIL","--max-time","8","--proto","=http,https","--proto-redir","=http,https","--",u.absoluteString])
        let current=headers(String(decoding:h ?? Data(),as:UTF8.self))
        let total=current["content-length"].flatMap(Double.init)
        let existing=(try? tmp.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/curl")
        var args=["-fsSL","--proto","=http,https","--proto-redir","=http,https","--connect-timeout","15","--speed-time","30","--speed-limit","1","-D",headFile.path,"-o",tmp.path,"-w","%{content_type}"]
        if existing>0 {
            guard let prior=prior,validator(current)==nil || validator(current)==prior else{throw Problem("Kaynak önceki veriyi doğrulamadı. Kısmi dosya korundu. Yeniden Başlat seçeneğini kullanın.")}
            try prior.write(to:meta,atomically:true,encoding:.utf8)
            args += ["-C","-","-H","If-Range: "+prior]
        }
        p.arguments=args+["--",u.absoluteString];p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
        p.standardInput=lease.file;try control.start(p)
        let start=Date()
        while p.isRunning {
            let bytes=(try? tmp.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
            let speed=Double(max(0,bytes-existing))/max(0.1,Date().timeIntervalSince(start))
            let eta=total.flatMap{speed>0 ? Int(max(0,$0-Double(bytes))/speed):nil}
            progress(total.map{$0>0 ? min(0.99,Double(bytes)/$0):0} ?? 0,String(format:"%.1f MB · %.1f KB/sn",Double(bytes)/1e6,speed/1000)+(eta.map{" · "+String($0)+" sn"} ?? ""))
            Thread.sleep(forTimeInterval:0.12)
        }
        p.waitUntilExit();try control.check()
        let mime=String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).lowercased()
        if existing>0 && [22,33,36].contains(p.terminationStatus){throw Problem("Kaynak devam isteğini reddetti. Kısmi dosya korundu. Yeniden Başlat seçeneğini kullanın.")}
        guard p.terminationStatus==0,!mime.contains("text/"),!mime.contains("json"),(try? tmp.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0 > 0 else{
            if !fm.fileExists(atPath:tmp.path){try? cleanWork(work)}
            throw Problem("Aktarım kesildi. Bağlantıyı kontrol edip devam ettirebilirsiniz.")
        }
        output=try place(tmp,folder,name,u.pathExtension.lowercased())
    } else {
        try checkExtractorResume(work,u,job.format)
        try control.check()
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:try engine())
        var args=common+["-f",job.format,"--newline","--no-color","--progress","--progress-template","download:K|%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s","--concurrent-fragments","4","-P",work.path,"-o","video.%(ext)s"]
        if let f=ffmpeg(){args+=["--ffmpeg-location",f]}
        p.arguments=args+["--",u.absoluteString];p.standardOutput=pipe;p.standardError=pipe;p.standardInput=lease.file;try control.start(p)
        var buffer=Data()
        while true {
            let bytes=pipe.fileHandleForReading.availableData
            if bytes.isEmpty{break}
            buffer.append(bytes)
            while let end=buffer.firstIndex(of:10){
                let parts=String(decoding:buffer[..<end],as:UTF8.self).components(separatedBy:"|")
                buffer.removeSubrange(...end)
                if parts.count==4,parts[0]=="K" {
                    let pct=Double(parts[1].trimmingCharacters(in:CharacterSet(charactersIn:" %"))) ?? 0
                    progress(pct/100,parts[2]+" · Kalan "+parts[3])
                }
            }
        }
        p.waitUntilExit()
        try control.check()
        let products=try fm.contentsOfDirectory(at:work,includingPropertiesForKeys:nil).filter{$0.deletingPathExtension().lastPathComponent=="video" && $0.pathExtension != "part"}
        guard p.terminationStatus==0,products.count==1 else{throw Problem("İndirme tamamlanamadı. Kaynak erişimi veya seçilen format değişmiş olabilir.")}
        output=try place(products[0],folder,name,products[0].pathExtension)
    }
    let file=try SavedFile(output)
    try? cleanWork(work)
    progress(1,"Tamamlandı")
    return file
}
func place(_ temp:URL,_ folder:URL,_ name:String,_ ext:String)throws -> URL {
    for n in 0..<10000 {
        let target=folder.appendingPathComponent(name+(n==0 ? "" : " ("+String(n)+")")).appendingPathExtension(ext)
        do {try fm.moveItem(at:temp,to:target);return target} catch {if !fm.fileExists(atPath:target.path){throw error}}
    }
    throw Problem("Dosya için kullanılabilir ad bulunamadı.")
}
