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
func download(_ job:Job,folder:URL,progress:@escaping(Double,String)->Void)throws {
    let u=try checked(job.url)
    guard validID(job.format) else{throw Problem("Kalite seçimi geçersiz.")}
    try mkdir(folder)
    let work=folder.appendingPathComponent(".kelebek-"+job.id.uuidString)
    try mkdir(work)
    defer {try? fm.removeItem(at:work)}
    let name=filename(job.title)
    if direct(u) {
        let tmp=work.appendingPathComponent("veri")
        let h=try? run("/usr/bin/curl",["-fsIL","--max-time","8","--proto","=http,https","--proto-redir","=http,https","--",u.absoluteString])
        let total=String(decoding:h ?? Data(),as:UTF8.self).components(separatedBy:.newlines).filter{$0.lowercased().hasPrefix("content-length:")}.last.flatMap{Double($0.dropFirst(15).trimmingCharacters(in:.whitespaces))}
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/curl")
        p.arguments=["-fsSL","--proto","=http,https","--proto-redir","=http,https","--connect-timeout","15","--speed-time","30","--speed-limit","1","-o",tmp.path,"-w","%{content_type}","--",u.absoluteString]
        p.standardOutput=pipe;p.standardError=FileHandle.nullDevice;try p.run()
        let start=Date()
        while p.isRunning {
            let bytes=(try? tmp.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
            let speed=Double(bytes)/max(0.1,Date().timeIntervalSince(start))
            let eta=total.flatMap{speed>0 ? Int(max(0,$0-Double(bytes))/speed):nil}
            progress(total.map{$0>0 ? min(0.99,Double(bytes)/$0):0} ?? 0,String(format:"%.1f MB · %.1f KB/sn",Double(bytes)/1e6,speed/1000)+(eta.map{" · "+String($0)+" sn"} ?? ""))
            Thread.sleep(forTimeInterval:0.25)
        }
        let mime=String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).lowercased()
        guard p.terminationStatus==0,!mime.contains("text/"),!mime.contains("json"),(try tmp.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)>0 else {throw Problem("Video dosyası indirilemedi. Adresi ve erişim iznini kontrol edin.")}
        try place(tmp,folder,name,u.pathExtension.lowercased())
    } else {
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:try engine())
        var args=common+["-f",job.format,"--newline","--no-color","--progress","--progress-template","download:K|%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s","--concurrent-fragments","4","-P",work.path,"-o","video.%(ext)s"]
        if let f=ffmpeg(){args+=["--ffmpeg-location",f]}
        p.arguments=args+["--",u.absoluteString];p.standardOutput=pipe;p.standardError=pipe;try p.run()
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
        let products=try fm.contentsOfDirectory(at:work,includingPropertiesForKeys:nil).filter{$0.deletingPathExtension().lastPathComponent=="video" && $0.pathExtension != "part"}
        guard p.terminationStatus==0,products.count==1 else{throw Problem("İndirme tamamlanamadı. Kaynak erişimi veya seçilen format değişmiş olabilir.")}
        try place(products[0],folder,name,products[0].pathExtension)
    }
    progress(1,"Tamamlandı")
}
func place(_ temp:URL,_ folder:URL,_ name:String,_ ext:String)throws {
    for n in 0..<10000 {
        let target=folder.appendingPathComponent(name+(n==0 ? "" : " ("+String(n)+")")).appendingPathExtension(ext)
        do {try fm.moveItem(at:temp,to:target);return} catch {if !fm.fileExists(atPath:target.path){throw error}}
    }
    throw Problem("Dosya için kullanılabilir ad bulunamadı.")
}
