import Foundation
import CryptoKit
import AVFoundation
import Darwin

let fm = FileManager.default
let resources = Bundle.main.resourceURL!
let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Kelebek")
let inbox = support.appendingPathComponent("Gelen")
let packageBuild = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "?"
let packageVersion = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "Geliştirme"
func logFailure(_ component:String,_ error:Error) {
    let e=error as NSError
    logDetail(component, "\(e.domain) (\(e.code)): \(e.localizedDescription)")
}
func logDetail(_ component:String,_ detail:String){
    let sanitized=["404","403","401","410","DRM","unsupported","timeout","ffmpeg","format"].first{detail.lowercased().contains($0.lowercased())} ?? "işlem"
    let safeComponent=component.contains("/") ? URL(fileURLWithPath:component).lastPathComponent:component
    let log=support.appendingPathComponent("kelebek.log")
    let line="\(Date().ISO8601Format()) [\(safeComponent)] \(sanitized)\n"
    try? mkdir(support)
    let fd=open(log.path,O_WRONLY|O_CREAT|O_APPEND|O_NOFOLLOW,0o600)
    guard fd>=0 else{return}
    defer{close(fd)}
    _=Data(line.utf8).withUnsafeBytes{Darwin.write(fd,$0.baseAddress,$0.count)}
}
func legacyFile(_ job:Job,defaultFolder:URL)throws -> URL {
    let folder=job.folderPath.map{ $0.hasPrefix("/") ? URL(fileURLWithPath:$0,isDirectory:true) : defaultFolder.appendingPathComponent($0,isDirectory:true) } ?? defaultFolder
    let formats:Set<String>=["mp4","webm","mkv","mov","m4v","ts"]
    let title=filename(job.title), explicit=URL(fileURLWithPath:title).pathExtension.lowercased()
    let ext = formats.contains(explicit) ? explicit : job.quality.components(separatedBy:" · ").map{$0.lowercased()}.first{formats.contains($0)}
    let matches=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey],options:.skipsHiddenFiles).filter{
        guard let a=try? $0.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),a.isRegularFile==true,a.isSymbolicLink != true else{return false}
        if formats.contains(explicit){return $0.pathExtension.lowercased()==explicit && ($0.lastPathComponent==title || $0.deletingPathExtension().lastPathComponent==title)}
        return $0.deletingPathExtension().lastPathComponent==title && (ext != nil ? $0.pathExtension.lowercased()==ext : formats.contains($0.pathExtension.lowercased()))
    }
    guard matches.count==1,let match=matches.first else{
        throw Problem(matches.isEmpty ? "İndirilen dosya kayıtlı klasörde bulunamadı." : "Aynı ada sahip birden fazla dosya var. İlgili dosyayı elle seçin.")
    }
    return match
}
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
    var autoContainer:Bool?
    var completedAt:Date?
    var requestDeadline:Date?
    var browserTracks:[String]?
    var browserBytes:[Int]?
    var expectedHeight:Int?
    var expectedWidth:Int?
    var turkishAudio:Bool?
    var expectedDuration:Double?
    var expectsAudio:Bool?
    var matchedHLS:Bool?
    var hlsOrigin:URL?
    var preferOffline:Bool?
    var safariMP4:Bool?
    var mp4Origin:String?
}
func browserTransferFolder(_ id:UUID)->URL {
    support.appendingPathComponent("SafariAktarim",isDirectory:true).appendingPathComponent(id.uuidString,isDirectory:true)
}
private struct MediaSpan {
    var start:Double?
    var end = -Double.infinity
    var interrupted=false
    var frames=0
    var previous:Double?
    var jumps=[(Int,Double,Double)]()
    var invalidTimeline=false
    func matches(_ other:MediaSpan, shift:Double)->Bool {
        guard !invalidTimeline,!other.invalidTimeline,frames==other.frames,jumps.count==other.jumps.count,
              frames==0 || abs((start ?? 0)-(other.start ?? 0)-shift)<0.003,
              frames==0 || abs(end-other.end-shift)<0.04 else{return false}
        return zip(jumps,other.jumps).allSatisfy { a,b in
            a.0==b.0 && abs(a.1-b.1-shift)<0.003 && abs(a.2-b.2-shift)<0.003
        }
    }

    mutating func append(_ time:Double,_ duration:Double) {
        if let last=previous {
            if time<last || jumps.count>=4096 {invalidTimeline=true}
            else if time-last>0.15 {jumps.append((frames,last,time))}
        }
        previous=time
        frames+=1
        if start==nil {start=time}
        else if time-end>0.15 || time-end < -0.15 {interrupted=true}
        end=max(end,time+duration)
    }
}

// Decode only a bounded overhang plus a 100 ms guard, without downmixing.
// Require every channel to be near digital silence for the entire interval.
// This is a read-only check. The published file retains every AAC packet.
private func quietAudioTail(_ file:URL,from offset:Double,seconds:Double,
                            control:TransferControl)throws ->Bool {
    guard seconds>0.25,seconds<=30,let tool=ffmpeg(),let probe=toolPath("ffprobe") else{return false}
    try control.check()
    let info=try run(probe,["-v","error","-protocol_whitelist","file","-select_streams","a:0",
                           "-show_entries","stream=channels","-of","csv=p=0",file.path])
    guard let channels=Int(String(decoding:info,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)),
          (1...8).contains(channels) else{return false}
    let p=Process(),pipe=Pipe()
    p.executableURL=URL(fileURLWithPath:tool)
    p.arguments=["-v","error","-xerror","-nostdin","-protocol_whitelist","file",
                 "-ss",String(max(0,offset-0.1)),"-i",file.path,"-map","0:a:0",
                 "-ar","48000","-c:a","pcm_s16le","-f","s16le","-"]
    p.standardOutput=pipe
    p.standardError=FileHandle.nullDevice
    p.standardInput=FileHandle.nullDevice
    try control.start(p)
    var low:UInt8?
    var count=0,energy:Int64=0,peak=0
    let limit=Int((seconds+0.3)*48000)*channels
    while true {
        let bytes=pipe.fileHandleForReading.availableData
        if bytes.isEmpty {break}
        for byte in bytes {
            if let first=low {
                let sample=Int(Int16(bitPattern:UInt16(first) | UInt16(byte)<<8))
                peak=max(peak,abs(sample))
                energy+=Int64(sample*sample)
                count+=1
                low=nil
            } else {low=byte}
        }
        if count>limit || peak>10 {pipe.fileHandleForReading.closeFile();break}
    }
    p.waitUntilExit()
    try control.check()
    return p.terminationStatus==0 && low==nil && count%channels==0 &&
        count>=Int(seconds*48000)*channels && count<=limit && peak<=10 && energy<=Int64(count)*9
}

private struct MediaCheck {
    let dimensions:String
    var quietTail:Double?
}

// Safari reports display pixels. ffprobe frame widths count stored samples.
func matchesDisplayWidth(_ stored:Int,_ expected:Int,_ ratio:String)->Bool {
    let pair=ratio.trimmingCharacters(in:.whitespacesAndNewlines).split(separator:":",omittingEmptySubsequences:false)
    guard stored>0,expected>0,pair.count==2,let n=UInt32(pair[0]),let d=UInt32(pair[1]),n>0,d>0 else{return false}
    return (Double(stored)*Double(n)/Double(d)).rounded()==Double(expected)
}

// Stream decoded frame metadata. No frames, file paths or probe output enter diagnostics.
@discardableResult
private func verifyMedia(_ file:URL,_ job:Job,_ control:TransferControl,
                         _ progress:(Double,String)->Void, original:URL?=nil, matchingTail:Double?=nil, mp4Source:URL?=nil, reference:(MediaSpan,MediaSpan)?=nil)throws -> MediaCheck {
    guard let probe=toolPath("ffprobe") else{throw Problem("Paket içindeki FFprobe bulunamadı.")}
    let process=Process(),pipe=Pipe()
    process.executableURL=URL(fileURLWithPath:probe)
    process.arguments=["-v","error","-protocol_whitelist","file","-err_detect","explode","-threads","4","-show_frames",
        "-show_entries","frame=media_type,best_effort_timestamp_time,duration_time,width,height:frame_side_data=",
        "-of","csv=p=0",file.path]
    process.standardOutput=pipe
    process.standardError=pipe
    process.standardInput=FileHandle.nullDevice
    let label="Ses ve görüntü doğrulanıyor"
    progress(0.90,label)
    try control.start(process)
    var buffer=Data(),video=MediaSpan(),audio=MediaSpan()
    var invalid=false,changedSize=false,width=0,height=0
    // Legacy jobs sometimes store yt-dlp's numeric format ID in quality.
    let pixels=job.quality.prefix(while:{$0.isNumber})
    let selected=job.expectedHeight ?? (job.quality.dropFirst(pixels.count).first=="p" ? Int(pixels) : nil) ?? 0
    var lastUpdate=Date()
    while true {
        let bytes=pipe.fileHandleForReading.availableData
        if bytes.isEmpty{break}
        buffer.append(bytes)
        for line in buffer.split(separator:10,omittingEmptySubsequences:false).dropLast() where !line.isEmpty {
            let parts=String(decoding:line,as:UTF8.self).split(separator:",",omittingEmptySubsequences:false)
            guard parts.count>=3,let time=Double(parts[1]),time.isFinite else{invalid=true;continue}
            let length=Double(parts[2]) ?? 0
            if parts[0]=="video",parts.count>=5,let w=Int(parts[3]),let h=Int(parts[4]),w>0,h>0 {
                if width==0 {width=w;height=h}
                if width != w || height != h {changedSize=true}
                video.append(time,length)
            } else if parts[0]=="audio" {
                audio.append(time,length)
            } else {invalid=true}
        }
        if let i=buffer.lastIndex(of:10){buffer.removeSubrange(...i)}
        if buffer.count>65536{invalid=true;buffer.removeAll()}
        if video.start != nil,let duration=job.expectedDuration, duration>0,lastUpdate.timeIntervalSinceNow < -0.5 {
            progress(min(0.99,0.90+video.end/duration*0.09),label)
            lastUpdate=Date()
        }
    }
    process.waitUntilExit()
    try control.check()
    guard process.terminationStatus==0,!invalid,buffer.isEmpty,let start=video.start else{
        throw Problem("Görüntü eksik veya dosya tam çözülemedi.",reason:"format")
    }
    var check=MediaCheck(dimensions:"\(width)×\(height)")
    guard !changedSize else{throw Problem("Görüntünün çözünürlüğü dosya içinde değişiyor.",reason:"format")}
    // A 1920x1080 HLS entry can contain a full-width cinema image without
    // letterbox bars. Only accept a consistent, full-width scope rendition
    // with an independent duration check. Report the decoded size as-is.
    let scope=((job.format=="browser-hls" && job.browserTracks != nil) || job.matchedHLS==true) && job.expectedDuration != nil &&
        job.expectedWidth==1920 && selected==1080 && width==1920 &&
        (768...960).contains(height) && height.isMultiple(of:2)
    let expectedWidth=job.expectedWidth ?? 0
    var widthOK=expectedWidth<=0 || width==expectedWidth
    if !widthOK, job.format=="browser-mp4", selected==height,
       let ratio=try? run(probe,["-v","error","-protocol_whitelist","file","-select_streams","v:0",
                                 "-show_entries","stream=sample_aspect_ratio","-of","csv=p=0",file.path]) {
        widthOK=matchesDisplayWidth(width,expectedWidth,String(decoding:ratio,as:UTF8.self))
    }
    if !widthOK || (selected>0 && selected != height && !scope) {
        let requested=expectedWidth>0 ? "\(expectedWidth)×\(selected)" : "\(selected)p"
        throw Problem("Kaynak \(requested) bildirdi, görüntü \(check.dimensions).",reason:"format")
    }
    if audio.start==nil && (job.expectsAudio==true || job.browserTracks?.count==2 || job.format.contains("+")){
        throw Problem("Beklenen ses akışı eksik.",reason:"partial")
    }
    // A complete MP4 can contain edits. Only accept gaps reproduced at the
    // same decoded frame indices and timestamps in both original and remux.
    if let (v,a)=reference {
        let shift=start-(v.start ?? start)
        guard video.matches(v,shift:shift),audio.matches(a,shift:shift) else{throw Problem("Kaynak zaman çizelgesi değişti.",reason:"partial")}
        video.interrupted=false;audio.interrupted=false
    } else if (video.interrupted || audio.interrupted),let source=mp4Source {
        progress(0.99,"Kaynakla ses ve görüntü karşılaştırılıyor")
        _=try verifyMedia(source,job,control,{_,_ in},reference:(video,audio))
        video.interrupted=false;audio.interrupted=false
    }
    if let duration=job.expectedDuration {
        guard abs(video.end-start-duration)<=0.75,!video.interrupted else{
            throw Problem("Görüntü eksik veya oynatma listesiyle uyuşmuyor.",reason:"partial")
        }
        if let first=audio.start {
            let delta=audio.end-video.end
            let aligned = !audio.interrupted && abs(first-start)<=0.25
            if aligned && abs(delta)<=0.25 && abs(audio.end-first-duration)<=0.75 {
                return check
            }
            // Some muxed VODs end on a short silent picture. Accept only if
            // decoding the original confirms the same offset within one frame.
            if aligned, (-0.75 ... -0.25).contains(delta), abs(audio.end-first-duration)<=0.75 {
                if let reference=matchingTail, abs(reference-delta)<=0.04 { return check }
                if let source=original {
                    _=try verifyMedia(source,job,control,progress,matchingTail:delta)
                    return check
                }
            }
            guard aligned,(job.browserTracks?.count==2 || (job.matchedHLS==true && job.format.contains("+"))),delta>0.25,delta<=30,
                  try quietAudioTail(file,from:video.end-min(first,start),seconds:delta,control:control) else {
                let difference=String(format:"%+.3f",delta)
                throw Problem("Ses ve görüntü zamanları uyuşmuyor. Ölçülen bitiş farkı \(difference) sn. İzler kesilmedi.",reason:"partial")
            }
            check.quietTail=delta
        }
    }
    if job.expectedDuration==nil,job.autoContainer==true,let first=audio.start {
        guard !video.interrupted,!audio.interrupted,abs(first-start)<=0.25,abs(audio.end-video.end)<=0.75 else{
            throw Problem("Ses ve görüntü zamanları uyuşmuyor.",reason:"partial")
        }
    }
    return check
}

// Remove only the known inputs of this exact job, never a user-selected folder.
func removeBrowserInputs(_ job:Job)throws {
    guard let tracks=job.browserTracks else{return}
    let folder=browserTransferFolder(job.id)
    guard fm.fileExists(atPath:folder.path) else{return}
    guard try folder.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true,
          tracks.allSatisfy({["ts","mp4"].contains($0)}) else{throw Problem("Aktarım klasörü doğrulanamadı.")}
    var expected=Set(tracks.enumerated().map{"\($0.offset)."+$0.element})
    if job.hlsOrigin != nil {expected.formUnion(["0","checkpoint"])}
    let entries=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey])
    guard try entries.allSatisfy({file in
        let values=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
        return expected.contains(file.lastPathComponent) && values.isRegularFile==true && values.isSymbolicLink != true
    }) else{throw Problem("Aktarım klasöründe tanınmayan dosya var.")}
    try fm.removeItem(at:folder)
}

// EXT-X-MEDIA can point to a separate rendition or to an in-band track.
// Do not silently choose the first stream when the embedded tags disagree.
private func turkishStream(_ file:URL,separate:Bool)throws -> Int {
    guard let probe=toolPath("ffprobe") else{throw Problem("FFprobe bulunamadı.")}
    let data=try run(probe,["-v","error","-protocol_whitelist","file","-select_streams","a",
                            "-show_entries","stream=index:stream_tags=language","-of","json",file.path])
    struct Response:Decodable {
        struct Stream:Decodable {let index:Int;let tags:[String:String]?}
        let streams:[Stream]
    }
    let streams=try JSONDecoder().decode(Response.self,from:data).streams
    func language(_ item:Response.Stream)->String {
        (item.tags?["language"] ?? "und").lowercased().components(separatedBy:"-")[0]
    }
    let matches=streams.filter{["tr","tur"].contains(language($0))}
    if matches.count==1{return matches[0].index}
    // A single untagged track in a specifically identified Turkish rendition
    // inherits the master label. An ambiguous multiplex must not inherit it.
    if separate,streams.count==1,["und",""].contains(language(streams[0])){return streams[0].index}
    throw Problem("Seçilen Türkçe ses parçası doğrulanamadı.",reason:"format")
}

private func publishBrowserTransfer(_ job:Job,_ tracks:[String],_ folder:URL,_ control:TransferControl,
                                    _ progress:(Double,String)->Void)throws -> SavedFile {
    let staging=browserTransferFolder(job.id)
    guard (1...2).contains(tracks.count),tracks.allSatisfy({["mp4","ts"].contains($0)}),let tool=ffmpeg() else {
        throw Problem("Safari aktarımı veya FFmpeg kullanılamıyor.")
    }
    try control.check()
    var inputs=[String](),files=[URL]()
    for (index,ext) in tracks.enumerated(){
        let file=staging.appendingPathComponent("\(index)."+ext)
        guard let values=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              values.isRegularFile==true,values.isSymbolicLink != true,let size=values.fileSize,size>0,
              job.browserBytes.map({$0.count==tracks.count && $0[index]==size}) ?? true else{
            throw Problem("Safari aktarım dosyası eksik veya değişmiş. Kaynağı Safari’den yeniden gönderin.",reason:"partial")
        }
        files.append(file)
        inputs += ["-protocol_whitelist","file","-i",file.path]
    }
    try mkdir(folder)
    guard let work=try partialDirectory(job,folder,create:true) else{throw Problem("Çalışma klasörü açılamadı.")}
    let lease=try TransferLease(work)
    defer{withExtendedLifetime(lease){}}
    progress(0.8,"Safari aktarımı birleştiriliyor")
    let separate=tracks.count==2
    var audio=separate ? "1:a:0" : "0:a:0?"
    var tags=[String]()
    if job.turkishAudio==true {
        let input=separate ? 1 : 0
        let index=try turkishStream(files[input],separate:separate)
        audio="\(input):\(index)"
        tags=["-metadata:s:a:0","language=tur"]
    }
    // Preserve one common timeline for separate HLS tracks. Normalizing each
    // input independently masks a delayed audio start. Never trim/pad either.
    let clock=separate ? ["-copyts","-avoid_negative_ts","make_zero"] : []
    for ext in ["mkv","mp4"] {
        try control.check()
        let output=work.appendingPathComponent("video.kelebek."+ext), process=Process()
        process.executableURL=URL(fileURLWithPath:tool)
        let maps=["-map","0:v:0","-map",audio,"-c","copy"]
        var arguments=["-v","error","-xerror","-nostdin","-y"]
        arguments.append(contentsOf:inputs)
        arguments.append(contentsOf:clock)
        arguments.append(contentsOf:maps)
        arguments.append(contentsOf:tags)
        arguments.append(output.path)
        process.arguments=arguments
        process.standardError=FileHandle.nullDevice
        process.standardInput=lease.file
        try control.start(process);process.waitUntilExit();try control.check()
        if process.terminationStatus==0 {
            let check=try verifyMedia(output,job,control,progress,original: !separate && job.hlsOrigin != nil ? files[0] : nil,
                mp4Source:job.format=="browser-mp4" && tracks==["mp4"] && job.browserBytes != nil ? files[0]:nil)
            try control.check()
            var result=try SavedFile(place(output,folder,filename(job.title),ext))
            result.dimensions=check.dimensions
            result.quietTail=check.quietTail
            try? cleanWork(work)
            return result
        }
    }
    throw Problem("Safari aktarımı oynatılabilir dosyaya dönüştürülemedi.")
}
func mkdir(_ u:URL) throws {try fm.createDirectory(at:u,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
func mediaHTTPFailure(_ code:Int)->Problem? {
    switch code {
    case 401:return Problem("Medya sunucusu bu istek için kimlik doğrulaması istiyor (HTTP 401).", reason:"http401")
    case 403:return Problem("Sunucu erişimi reddetti (HTTP 403).",reason:"http403")
    case 404:return Problem("Medya sunucusu kaynağı bulamadı (HTTP 404).", reason:"http404")
    case 410:return Problem("Kaynak artık sunulmuyor (HTTP 410).", reason:"http410")
    default:return nil
    }
}
func extractorFailure(_ detail:String)->Problem {
    logDetail("yt-dlp",detail)
    let s=detail.lowercased()
    if s.contains("drm protected") || s.contains("drm-protected"){return Problem("Video DRM ile korunuyor.", reason:"drm")}
    if s.contains("not a bot") || s.contains("not a robot"){return Problem("YouTube otomatik erişim doğrulaması istiyor.")}
    if s.contains("failed to load python") || s.contains("library load disallowed"){return Problem("macOS paket içindeki Python motorunu yükleyemedi. Ayrıntılar kelebek.log dosyasında.")}
    for (code,status) in [(401,"unauthorized"),(404,"not found"),(410,"gone"),(403,"forbidden")] {
        if (s.contains("http error "+String(code)) || s.contains(String(code)+": "+status)),
           let problem=mediaHTTPFailure(code){return problem}
    }
    if s.contains("sign in") || s.contains("login") || s.contains("cookies") || s.contains("private video"){return Problem("Site erişimi reddetti veya oturum istiyor. Kelebek tarayıcı çerezlerini otomatik kullanmaz.")}
    if s.contains("javascript runtime") || s.contains("challenge solving"){return Problem("YouTube çözümlemesi için JavaScript doğrulaması tamamlanamadı.")}
    if s.contains("timed out") || s.contains("network") || s.contains("connection") || s.contains("resolve host"){return Problem("Ağ bağlantısı kurulamadı veya süre doldu.", reason:"network")}
    if s.contains("unsupported url"){return Problem("Video bağlantısı bu çıkarıcı tarafından desteklenmiyor.", reason:"unsupported")}
    if s.contains("ffmpeg") && ffmpeg()==nil{return Problem("Bu ses ve görüntü akışlarını birleştirmek için FFmpeg gerekli.")}
    if ["requested format is not available","no video formats","no formats found"].contains(where:s.contains){return Problem("Seçilen format kaynakta kullanılamıyor. Kaliteleri yeniden getirin.", reason:"format")}
    return Problem("Video çözümlenemedi veya artık erişilebilir değil. Ayrıntılar kelebek.log dosyasında.")
}
// Volatile only: old jobs and the saved queue never contain header values.
final class SafariRequestContext: NSObject {
    static let jobs: NSCache<NSUUID, SafariRequestContext> = {
        let cache=NSCache<NSUUID, SafariRequestContext>()
        cache.countLimit=64
        return cache
    }()
    let source:URL
    let referer:URL
    private let expires=Date().addingTimeInterval(30*60)

    init?(source:URL, value:String?, observedHLS:Bool=false) {
        guard observedHLS || source.pathExtension.lowercased()=="m3u8", let value, value==value.trimmingCharacters(in:.whitespacesAndNewlines),
              !value.contains(where:{$0.isNewline}), let ref=try? checked(value), ref.query==nil, ref.fragment==nil,
              let scheme=source.scheme?.lowercased(), scheme==ref.scheme?.lowercased(),
              source.host?.lowercased()==ref.host?.lowercased() else{return nil}
        let standard=scheme=="https" ? 443:80
        guard (source.port ?? standard)==(ref.port ?? standard) else{return nil}
        self.source=source;self.referer=ref
    }
    func configure(_ process:Process, for url:URL) {
        guard url==source, expires>Date() else{return}
        var env=process.environment ?? ProcessInfo.processInfo.environment
        env["KELEBEK_HLS_SOURCE"]=source.absoluteString;env["KELEBEK_HLS_REFERER"]=referer.absoluteString
        process.environment=env
    }
}
private final class ProcessDiagnostics: @unchecked Sendable {
    var text = ""
}
func run(_ path:String,_ args:[String],extractor:Bool=false,trace:MediaTrace?=nil,context:SafariRequestContext?=nil) throws -> Data {
    let p=Process(), pipe=Pipe()
    p.executableURL=URL(fileURLWithPath:path); p.arguments=args; p.standardOutput=pipe
    let errors=Pipe(), diagnostic=ProcessDiagnostics()
    if let trace=trace{trace.configure(p)}
    if let context{context.configure(p,for:context.source)}
    p.standardError=errors
    let started=Date()
    do {try p.run()} catch {logFailure(path,error);throw Problem("Yardımcı işlem başlatılamadı: "+p.executableURL!.lastPathComponent)}
    // Drain both pipes concurrently. Extractor stderr can include sensitive URLs.
    let readErrors=DispatchWorkItem {
        diagnostic.text=String(decoding:errors.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
    }
    DispatchQueue.global(qos:.utility).async(execute:readErrors)
    let data=pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    readErrors.wait()
    trace?.add("yt-dlp",p.terminationStatus==0 ? "ok":"fail",["durationMs":Int(-started.timeIntervalSinceNow*1000),"exit":Int(p.terminationStatus)])
    if p.terminationStatus != 0 {
        let detail=diagnostic.text
        logDetail(path,"Çıkış: \(p.terminationStatus), neden: \(p.terminationReason.rawValue)")
        if p.terminationReason == .uncaughtSignal {throw Problem("İndirme motoru sistem tarafından sonlandırıldı.")}
        if extractor{throw extractorFailure(detail)}
        if !detail.isEmpty{logDetail(URL(fileURLWithPath:path).lastPathComponent,detail)}
        throw Problem("Kaynağa erişilemedi. Ağ veya kaynak yanıtını kontrol edin.")
    }
    if extractor,!diagnostic.text.isEmpty {
        logDetail("yt-dlp",diagnostic.text)
    }
    return data
}
// Test executables live next to the staged app. Installed applications only use their own resources.
func runtimeResources()->URL {
    if Bundle.main.bundleURL.pathExtension=="app" { return resources }
    return URL(fileURLWithPath:CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
        .appendingPathComponent("root/Kelebek.app/Contents/Resources")
}
func engine() throws -> String {
    let file=runtimeResources().appendingPathComponent("yt-dlp/yt-dlp")
    guard fm.isExecutableFile(atPath:file.path) else {throw Problem("Paket içindeki indirme motoru bulunamadı. Kelebek paketini yeniden kurun.")}
    return file.path
}
func toolPath(_ name:String)->String? {
    let path=runtimeResources().appendingPathComponent("media/"+name).path
    return fm.isExecutableFile(atPath:path) ? path : nil
}
func ffmpeg()->String? {toolPath("ffmpeg")}
let common=["--ignore-config","--no-cache-dir","--no-playlist","--socket-timeout","20","--retries","2"]
    + (ffmpeg().map{["--ffmpeg-location",$0]} ?? [])
    + (toolPath("deno").map{["--js-runtimes","deno:"+$0]} ?? [])
func direct(_ u:URL)->Bool {["mp4","webm","mov","m4v"].contains(u.pathExtension.lowercased())}
func validID(_ s:String)->Bool {s.range(of:#"\A[A-Za-z0-9_.-]{1,100}(\+[A-Za-z0-9_.-]{1,100})?\z"#,options:.regularExpression) != nil}
struct PlaylistTrack {
    let id:String, address:String
    let height:Int, audioOnly:Bool, videoOnly:Bool
    init?(_ row:[String:Any]){
        guard row["has_drm"] as? Bool != true,let id=row["format_id"] as? String,validID(id),!id.contains("+"),
              let address=row["url"] as? String,(try? checked(address)) != nil else{return nil}
        self.id=id;self.address=address;self.height=row["height"] as? Int ?? 0
        audioOnly=row["vcodec"] as? String=="none"
        videoOnly=row["acodec"] as? String=="none"
    }
}
struct Info {
    let title:String;let formats:[Format];let thumbnail:String?
    var sources:[String]=[]
    var tracks:[PlaylistTrack]=[]
    // Keep media addresses local. Return only exact matches and safe extractor IDs.
    func handoff(_ choices:[[String:Any]])->[String:String] {
        var result=[String:String]()
        for (i,c) in choices.prefix(16).enumerated() {
            guard let url=c["video"] as? String,let height=c["height"] as? Int,height>0,
                  let video=tracks.last(where:{!$0.audioOnly && $0.address==url && $0.height==height}) else{continue}
            if let audio=c["audio"] as? String,!audio.isEmpty {
                guard let track=tracks.last(where:{$0.audioOnly && !$0.videoOnly && $0.address==audio}) else{continue}
                result[String(i)]=video.id+"+"+track.id
            } else if !video.videoOnly && c["turkish"] as? Bool != true {
                result[String(i)]=video.id
            }
        }
        return result
    }
}
func probe(_ u:URL,operation:String?=nil,events:[[String:Any]] = [],context:SafariRequestContext?=nil)throws ->Info {
    let trace=MediaTrace(operation,u.absoluteString)
    trace?.events=Array(events.prefix(72));trace?.add("probe","start")
    do {let result=try probeSource(u,trace,context);trace?.finish("probe");return result}
    catch {trace?.finish("probe",error);throw error}
}
extension ThreadsPost {
    static func resolve(_ u:URL,_ code:String)throws -> [URL] {
        guard u.scheme=="https",u.port==nil else{throw Problem("Threads için HTTPS gönderi adresi kullanın.")}
        let page=SocialLink.normalized(u).absoluteString
        let data:Data
        do {
            data=try run("/usr/bin/curl",["-q","-fsSL","--compressed","--max-time","18","--max-filesize","16777216","--retry","1","--proto","=https","--proto-redir","=https","--",page])
        }catch{throw Problem("Threads gönderisine erişilemedi. Bağlantıyı ve gönderinin herkese açık olduğunu kontrol edin.")}
        var urls=try videos(String(decoding:data,as:UTF8.self),code)
        if urls.isEmpty,let preview=try? run("/usr/bin/curl",["-q","-fsSL","--compressed","--max-time","10","--max-filesize","8388608","--proto","=https","--proto-redir","=https","--",page+"/embed"]){
            urls=try videos(String(decoding:preview,as:UTF8.self),code,embedded:true)
        }
        if urls.isEmpty {urls=PostResult().rendered(u,code)}
        guard !urls.isEmpty else{throw Problem("Threads indirilebilir bir video sunmadı. Gönderi oturum gerektirebilir. Safari’de videoyu açıp tekrar deneyin.")}
        return urls
    }
}
private func resolveShare(_ link:URL)throws ->URL {
    guard SocialLink.isShort(link),link.scheme=="https" else{return SocialLink.normalized(link)}
    // Stop after each redirect. Never pass credentials or follow a short link into an unrelated site.
    var target=link
    for _ in 0..<5 {
        let data=try run("/usr/bin/curl",["-q","-sSI","--max-time","8","--proto","=https","--",target.absoluteString])
        let response=headers(String(decoding:data,as:UTF8.self))
        guard let location=response["location"],let next=URL(string:location,relativeTo:target)?.absoluteURL else{break}
        guard next.scheme=="https",next.port==nil, next.user==nil,next.password==nil,SocialLink.site(next) != nil || SocialLink.site(target)?.acceptsMedia(next)==true else{
            throw Problem("Paylaşım başka bir siteye yönlendirdi. Asıl gönderi adresini kullanın.")
        }
        if next==target {break}
        target=next
    }
    return SocialLink.normalized(target)
}
private func socialPreviews(_ url:URL)throws ->[MediaChoice] {
    guard let site=SocialLink.site(url),url.scheme=="https" else{return []}
    let data=try run("/usr/bin/curl",["-q","-fsS","--compressed","--max-time","15","--max-filesize","8388608","--proto","=https","--",url.absoluteString])
    return try MediaChoice.previews(String(decoding:data,as:UTF8.self),site:site)
}
// The bundled FFmpeg 7.1 build has only the AV1 hardware wrapper (no
// libdav1d or libaom). Its presence in -decoders does not imply that
// ffprobe -show_frames can decode AV1 on this Mac. Keep the best verifiable
// representation per height, including VP9, HEVC and AVC.
func compatibleRows(_ rows:[[String:Any]]) -> [[String:Any]] {
    rows.filter { row in
        let codec=(row["vcodec"] as? String ?? "").lowercased()
        return !codec.hasPrefix("av01") && !codec.hasPrefix("av1")
    }
}
private func probeSource(_ raw:URL,_ trace:MediaTrace?,_ context:SafariRequestContext?)throws ->Info {
    let u=try resolveShare(raw)
    if let code=ThreadsPost.code(u){
        let urls=try ThreadsPost.resolve(u,code)
        let formats=urls.indices.map{Format(id:"threads-"+String($0),label:"Video "+String($0+1)+" · En iyi MP4")}
        return Info(title:"Threads "+code,formats:formats,thumbnail:nil)
    }
    if direct(u){return Info(title:u.deletingPathExtension().lastPathComponent,formats:[Format(id:"best",label:"Otomatik (En iyi kalite)")],thumbnail:nil)}
    trace?.add("yt-dlp","start")
    let data:Data
    do {data=try run(try engine(),common+["--dump-single-json","--",u.absoluteString],extractor:true,trace:trace,context:context)}
    catch {
        trace?.add("yt-dlp","fail")
        if let e=error as? Problem,["unsupported","format"].contains(e.reason),let site=SocialLink.site(u),
           let choices=try? socialPreviews(u),!choices.isEmpty {
            return Info(title:site.rawValue,formats:choices.enumerated().map{Format(id:"preview-"+String($0.offset),label:$0.element.label+" · MP4")},thumbnail:nil)
        }
        throw error
    }
    guard let item=try JSONSerialization.jsonObject(with:data) as? [String:Any] else{throw Problem("Çıkarıcı geçerli video bilgisi döndürmedi.")}
    trace?.add("yt-dlp","ok",["extractor":item["extractor_key"] as? String ?? "other"])
    guard item["has_drm"] as? Bool != true else{throw Problem("Video DRM ile korunuyor.", reason:"drm")}
    if let entries=item["entries"] as? [Any] {
        var sources=[String]()
        for case let entry as [String:Any] in entries where entry["has_drm"] as? Bool != true {
            let webpage=entry["webpage_url"] as? String
            let standalone=entry["requested_formats"] == nil && entry["acodec"] as? String != "none" && entry["vcodec"] as? String != "none"
            let candidate=(webpage != nil && webpage != u.absoluteString) ? webpage : (standalone ? entry["url"] as? String : nil)
            if let candidate=candidate,candidate != u.absoluteString,(try? checked(candidate)) != nil,!sources.contains(candidate) {
                sources.append(candidate)
                if sources.count==8 {break}
            }
        }
        guard !sources.isEmpty else{throw Problem("Sayfa bir medya listesi döndürdü. Oynatıcıdan bir kaynak seçin.")}
        return Info(title:"Medya listesi",formats:[],thumbnail:nil,sources:sources)
    }
    let clear=(item["formats"] as? [[String:Any]] ?? []).filter{($0["has_drm"] as? Bool) != true}
    let rows=compatibleRows(clear)
    if clear.count>rows.count && !rows.contains(where:{$0["vcodec"] as? String != "none"}) {
        throw Problem("Yalnız AV1 görüntü sunuluyor. Bu pakette AV1 doğrulaması desteklenmiyor.",reason:"codec")
    }
    let audio=rows.last{($0["vcodec"] as? String)=="none" && ($0["acodec"] as? String) != "none"}?["format_id"] as? String
    let merger=ffmpeg()
    var formats=[Format]()
    var heights=Set<Int>()
    let labels=[4320:" (8K)",2160:" (4K)",1440:" (2K)",1080:" (Full HD)",720:" (HD)"]
    for row in rows.reversed() {
        guard var id=row["format_id"] as? String,validID(id),row["vcodec"] as? String != "none" else{continue}
        if row["acodec"] as? String=="none",let audio=audio {
            guard merger != nil,validID(audio) else{continue}
            id+="+"+audio
        }
        if formats.isEmpty {formats.append(Format(id:id,label:"Otomatik (En iyi kalite)"))}
        if let h=row["height"] as? Int,h>0,heights.insert(h).inserted {
            formats.append(Format(id:id,label:"\(h)p"+(labels[h] ?? "")))
        }
    }
    if rows.isEmpty && (item["formats"] as? [[String:Any]])?.contains(where:{($0["has_drm"] as? Bool)==true})==true{throw Problem("Video DRM ile korunuyor.", reason:"drm")}
    guard !formats.isEmpty else{
        logDetail("Formatlar","Kaynak satırı: \(rows.count), ayrı ses: \(audio != nil), FFmpeg: \(merger != nil)")
        if merger==nil && audio != nil {throw Problem("Paket içindeki FFmpeg bulunamadı.")}
        throw Problem("Kaynak indirilebilir bir video formatı sunmadı.", reason:"format")
    }
    return Info(title:item["title"] as? String ?? "Video",formats:formats,thumbnail:item["thumbnail"] as? String,tracks:rows.compactMap(PlaylistTrack.init))
}
func filename(_ s:String)->String {
    let name=s.components(separatedBy:CharacterSet(charactersIn:"/:\\%").union(.controlCharacters)).joined(separator:"_").trimmingCharacters(in:CharacterSet(charactersIn:". "))
    return name.isEmpty ? "Video" : String(name.prefix(90))
}
struct SavedFile:Codable {
    let path:String
    let device,inode:UInt64
    var bytes:Int64?
    var dimensions:String?
    var quietTail:Double?
    let created:Date?
    init(_ url:URL)throws {
        let attrs=try fm.attributesOfItem(atPath:url.path)
        guard let d=attrs[.systemNumber] as? NSNumber,let i=attrs[.systemFileNumber] as? NSNumber else{throw Problem("Dosya kimliği okunamadı.")}
        bytes=(attrs[.size] as? NSNumber)?.int64Value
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
        do {try p.run()} catch {logFailure("Yardımcı işlem başlatılamadı",error);throw Problem("İndirme işlemi başlatılamadı. Paket bileşenlerini kontrol edin.")};process=p
    }
    func stop(){
        lock.lock();defer{lock.unlock()};stopped=true
        guard let p=process,p.isRunning else{return}
        let pid=p.processIdentifier
        if getpgid(pid)==pid{kill(-pid,SIGTERM)}else{p.terminate()}
    }
}
func workDirectory(_ job:Job,_ folder:URL)->URL{folder.appendingPathComponent(".kelebek-"+job.id.uuidString)}
func hasPartialTransfer(_ job:Job,_ folder:URL)->Bool {
    if job.hlsOrigin != nil {return fm.fileExists(atPath:browserTransferFolder(job.id).appendingPathComponent("0").path)}
    if let tracks=job.browserTracks {
        return tracks.enumerated().allSatisfy{fm.fileExists(atPath:browserTransferFolder(job.id).appendingPathComponent("\($0.offset)."+$0.element).path)}
    }
    let dir=workDirectory(job,folder)
    let files=(try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.fileSizeKey])) ?? []
    return files.contains { file in
        let payload=file.lastPathComponent=="veri" || file.lastPathComponent.hasPrefix("video.")
        return payload && ((try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)>0
    }
}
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
// Safari supplies the frame origin, never the page path, query or cookies.
// Keep the same headers for probe, transfer and resume. Never redirect a referer.
func mp4Options(_ target:URL,_ origin:String?) -> [String] {
    guard let origin, target.scheme=="https",let ref=try? checked(origin),
          ref.scheme=="https",let host=ref.host,!host.isEmpty,origin=="https://"+host else{return []}
    return ["--referer",origin+"/","--max-redirs","0"]
}
func headers(_ text:String)->[String:String]{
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
private func checkExtractorResume(_ work:URL, _ url:URL, _ format:String,_ context:SafariRequestContext?)throws {
    let files=try fm.contentsOfDirectory(at:work,includingPropertiesForKeys:nil)
    let partials=files.filter{$0.pathExtension=="part"}
    guard !partials.isEmpty,!files.contains(where:{$0.pathExtension=="ytdl"}) else{return}
    let data=try run(try engine(),common+["-J","-f",format,"--",url.absoluteString],context:context)
    guard let info=try JSONSerialization.jsonObject(with:data) as? [String:Any] else{throw Problem("Kaynak doğrulanamadı.")}
    let formats=info["requested_formats"] as? [[String:Any]] ?? [info]
    for part in partials {
        let size=try part.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        if size==0{continue}
        let begin=max(0,size-4096),reason=Problem("Kaynak kısmi dosyayı doğrulamadı. Yeniden Başlat seçeneğini kullanın.")
        let matches=formats.filter{formats.count==1 || part.lastPathComponent.contains(".f"+($0["format_id"] as? String ?? "")+".")}
        guard matches.count==1,let media=matches[0]["url"] as? String,let link=try? checked(media) else{throw reason}
        let response=work.appendingPathComponent("aralik-yaniti")
        var args=["-q","-g","-fsSL","--proto","=http,https","--proto-redir","=http,https","--max-time","20","--max-filesize","4096","-D",response.path,"-r","\(begin)-\(size-1)"]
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
    let trace=MediaTrace(job.id.uuidString,job.url);trace?.add("download","start")
    do {
        var retries=0
        while true {
            try control.check()
            do {
                let out=try performDownload(job,folder:folder,control:control,trace:trace,progress:progress)
                trace?.finish("download");return out
            } catch let e as Problem where ["direct-network","network"].contains(e.reason) && retries<Recovery.delays.count {
                retries+=1
                for _ in 0..<(10*Recovery.delays[retries-1]){try control.check();Thread.sleep(forTimeInterval:0.1)}
            }
        }
    }
    catch {trace?.finish("download",error);throw error}
}
private func performDownload(_ job:Job,folder:URL,control:TransferControl=TransferControl(),trace:MediaTrace?,progress:@escaping(Double,String)->Void)throws -> SavedFile {
    if let tracks=job.browserTracks {
        var local=job
        if let origin=job.hlsOrigin {
            let staging=browserTransferFolder(job.id)
            if job.preferOffline==true,!fm.fileExists(atPath:staging.appendingPathComponent("checkpoint").path),
               let offline=try OfflineMovie.fetch(job,origin,control,progress){return offline}
            local.browserBytes=try receiveHLS(job,origin,tracks,control,progress)
        }
        return try publishBrowserTransfer(local,tracks,folder,control,progress)
    }
    var u=try resolveShare(checked(job.url))
    if job.format.hasPrefix("preview-"),SocialLink.site(u) != nil {
        let choices=try socialPreviews(u)
        guard let i=Int(job.format.dropFirst(8)),choices.indices.contains(i) else{throw Problem("Önizleme değişti. Kaliteleri yeniden getirin.")}
        u=choices[i].url
    }
    if let code=ThreadsPost.code(u),job.format.hasPrefix("threads-"){
        let urls=try ThreadsPost.resolve(u,code)
        guard let index=Int(job.format.dropFirst(8)),urls.indices.contains(index) else{throw Problem("Threads videosu değişti. Kaliteleri yeniden getirin.")}
        u=urls[index]
    }
    guard validID(job.format) else{throw Problem("Kalite seçimi geçersiz.")}
    try mkdir(folder)
    guard let work=try partialDirectory(job,folder,create:true) else{throw Problem("Çalışma klasörü oluşturulamadı.")}
    let lease=try TransferLease(work)
    defer {withExtendedLifetime(lease){}}
    let name=filename(job.title)
    var validated:MediaCheck?
    func publish(_ source:URL,_ ext:String)throws -> URL {
        guard job.autoContainer==true else{return try place(source,folder,name,ext)}
        guard let tool=ffmpeg() else{throw Problem("Paket içindeki FFmpeg bulunamadı.")}
        for container in ["mkv","mp4"] {
            if ext.lowercased()==container {
                validated=try verifyMedia(source,job,control,progress)
                return try place(source,folder,name,container)
            }
            let temp=work.appendingPathComponent("video.kelebek."+container)
            let process=Process(),pipe=Pipe()
            process.executableURL=URL(fileURLWithPath:tool)
            process.arguments=["-v","error","-nostdin","-y","-i",source.path,"-map","0:v","-map","0:a?","-c","copy",temp.path]
            process.standardInput=lease.file;process.standardError=pipe
            let conversion=Date();trace?.add("ffmpeg","start");try control.start(process)
            let detail=String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
            process.waitUntilExit();try control.check()
            trace?.add("ffmpeg",process.terminationStatus==0 ? "ok":"fail",["durationMs":Int(-conversion.timeIntervalSinceNow*1000),"exit":Int(process.terminationStatus)])
            if process.terminationStatus==0 {
                validated=try verifyMedia(temp,job,control,progress,mp4Source:job.safariMP4==true ? source:nil)
                return try place(temp,folder,name,container)
            }
            logDetail("FFmpeg "+container,detail)
            try? fm.removeItem(at:temp)
            if detail.contains("No space left"){throw Problem("İndirme klasöründe yeterli boş alan yok.")}
        }
        throw Problem("Kaynak MKV veya MP4 içine kayıpsız aktarılamadı.")
    }
    let output:URL
    if direct(u) || job.safariMP4==true {
        let tmp=work.appendingPathComponent("veri"), headFile=work.appendingPathComponent("yanit")
        let meta=work.appendingPathComponent("dogrulama")
        let prior=(try? String(contentsOf:meta,encoding:.utf8)) ?? validator(headers((try? String(contentsOf:headFile,encoding:.isoLatin1)) ?? ""))
        let options=mp4Options(u,job.safariMP4==true ? job.mp4Origin:nil)
        let h=try? run("/usr/bin/curl",["-q"]+options+["-g","-fsIL","--max-time","8","--proto","=http,https","--proto-redir","=http,https","--",u.absoluteString])
        let current=headers(String(decoding:h ?? Data(),as:UTF8.self))
        var total=current["content-length"].flatMap(Int64.init)
        // Foundation can cache resourceValues on the same URL while curl is writing.
        func receivedBytes()->Int {
            let attrs=try? fm.attributesOfItem(atPath:tmp.path)
            return (attrs?[.size] as? NSNumber)?.intValue ?? 0
        }
        let existing=receivedBytes()
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/curl")
        var args=["-q","-g"]+options+["-fsSL","--proto","=http,https","--proto-redir","=http,https","--connect-timeout","15","--speed-time","30","--speed-limit","1","-D",headFile.path,"-o",tmp.path,"-w","%{content_type}"]
        if existing>0 {
            guard let prior=prior,validator(current)==nil || validator(current)==prior else{throw Problem("Kaynak önceki veriyi doğrulamadı. Kısmi dosya korundu. Yeniden Başlat seçeneğini kullanın.")}
            try prior.write(to:meta,atomically:true,encoding:.utf8)
            args += ["-C","-","-H","If-Range: "+prior]
        }
        p.arguments=args+["--",u.absoluteString];p.standardOutput=pipe
        let errFile=fm.temporaryDirectory.appendingPathComponent("curl-"+UUID().uuidString)
        guard fm.createFile(atPath:errFile.path,contents:nil,attributes:[.posixPermissions:0o600]) else{throw Problem("İşlem günlüğü oluşturulamadı.")}
        defer{try? fm.removeItem(at:errFile)}
        let err=try FileHandle(forWritingTo:errFile);defer{try? err.close()}
        p.standardError=err
        p.standardInput=lease.file;try control.start(p)
        var meter=RateMeter()
        _=meter.update(Int64(existing),total:total)
        while p.isRunning {
            let bytes=receivedBytes()
            if total==nil,let raw=try? String(contentsOf:headFile,encoding:.isoLatin1),
               let n=headers(raw)["content-length"].flatMap(Int64.init),n>0,n<Int64.max-Int64(existing) {
                total=n+Int64(existing)
            }
            let sample=meter.update(Int64(bytes),total:total)
            if bytes>existing {progress(min(0.99,sample.fraction ?? 0),sample.detail)}
            Thread.sleep(forTimeInterval:0.12)
        }
        p.waitUntilExit();try control.check()
        var lastHTTP:Int?
        if let headers=try? String(contentsOf:headFile,encoding:.isoLatin1){
            for line in headers.components(separatedBy:.newlines) where line.hasPrefix("HTTP/"){
                if let code=line.split(separator:" ").dropFirst().first.flatMap({Int($0)}){
                    lastHTTP=code
                    trace?.add((300..<400).contains(code) ? "redirect":"http",code>=400 ? "fail":"seen",["http":code])
                }
            }
        }
        let mime=String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).lowercased()
        if p.terminationStatus != 0 {logDetail("curl","Çıkış: \(p.terminationStatus) "+((try? String(contentsOf:errFile,encoding:.utf8)) ?? ""))}
        if let code=lastHTTP,Recovery.retryable.contains(code),p.terminationStatus != 0 {
            throw Problem("Sunucu geçici olarak yanıt veremiyor (HTTP \(code)).",reason:"direct-network")
        }
        if existing>0 && [22,33,36].contains(p.terminationStatus){throw Problem("Kaynak devam isteğini reddetti. Kısmi dosya korundu. Yeniden Başlat seçeneğini kullanın.")}
        if p.terminationStatus != 0,existing>0,receivedBytes()>existing,
           let raw=try? String(contentsOf:headFile,encoding:.isoLatin1){
            let interrupted=headers(raw)
            if lastHTTP != 206 || interrupted["content-range"]?.lowercased().hasPrefix("bytes \(existing)-") != true ||
                (validator(interrupted) != nil && validator(interrupted) != prior) {
                let file=try FileHandle(forWritingTo:tmp);defer{try? file.close()}
                try file.truncate(atOffset:UInt64(existing))
                throw Problem("Devam aralığı uyuşmadı. Önceki kısım korundu. Yeniden Başlat seçeneğini kullanın.",reason:"partial")
            }
        }
        guard p.terminationStatus==0,!mime.contains("text/"),!mime.contains("json"),receivedBytes()>0 else{
            if !fm.fileExists(atPath:tmp.path){try? cleanWork(work)}
            // Some curl versions return a transport code after receiving
            // error headers. Report the final response, even without tracing.
            if let code=lastHTTP,let problem=mediaHTTPFailure(code){throw problem}
            switch p.terminationStatus {
            case 5,6,7,18,28,52,55,56: throw Problem("Ağ aktarımı kesildi. Bağlantınızı kontrol edip devam ettirin.",reason:"direct-network")
            case 22: throw Problem("Sunucu medya isteğini reddetti. Güncel bağlantıyı kontrol edin.")
            case 23: throw Problem("Dosya yazılamadı. İndirme klasörünü ve boş alanı kontrol edin.")
            case 0: throw Problem("Kaynak video yerine boş dosya, metin veya giriş sayfası gönderdi.")
            default: throw Problem("Aktarım işlemi başarısız oldu (kod \(p.terminationStatus)).")
            }
        }
        let finalHeaders=headers(try String(contentsOf:headFile,encoding:.isoLatin1))
        let size=Int64(receivedBytes())
        guard let status=lastHTTP, Recovery.complete(status:status,headers:finalHeaders,size:size,start:Int64(existing)),
              existing==0 || validator(finalHeaders)==nil || validator(finalHeaders)==prior else {
            if existing>0,let handle=try? FileHandle(forWritingTo:tmp){
                try handle.truncate(atOffset:UInt64(existing));try handle.close()
            }
            throw Problem("Dosya boyutu veya devam aralığı doğrulanamadı. Yeniden Başlat seçeneğini kullanın.",reason:"partial")
        }
        output=try publish(tmp,job.safariMP4==true ? "mp4":u.pathExtension.lowercased())
    } else {
        let context=SafariRequestContext.jobs.object(forKey:job.id as NSUUID)
        try checkExtractorResume(work,u,job.format,context?.source==u ? context:nil)
        try control.check()
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:try engine())
        let started=Date();trace?.add("yt-dlp","start")
        let args=common+["--abort-on-unavailable-fragments","-f",job.format,"--newline","--no-color","--progress","--progress-template","download:K|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress._percent_str)s","--concurrent-fragments","4","--print","after_move:KELEBEK_PATH:%(filepath)s","-P",work.path,"-o","video.%(ext)s"]
        trace?.configure(p)
        context?.configure(p,for:u)
        p.arguments=args+["--",u.absoluteString];p.standardOutput=pipe;p.standardError=pipe;p.standardInput=lease.file;try control.start(p)
        var buffer=Data()
        var diagnostic=""
        var reportedPath:String?
        while true {
            let bytes=pipe.fileHandleForReading.availableData
            if bytes.isEmpty{break}
            buffer.append(bytes)
            while let end=buffer.firstIndex(of:10){
                let parts=String(decoding:buffer[..<end],as:UTF8.self).components(separatedBy:"|")
                buffer.removeSubrange(...end)
                if parts.count==1,parts[0].hasPrefix("KELEBEK_PATH:") {
                    reportedPath=String(parts[0].dropFirst("KELEBEK_PATH:".count))
                }else if parts.count==6,parts[0]=="K",let bytes=Int64(parts[1]) {
                    let total=Int64(parts[2]) ?? Int64(parts[3])
                    let sample=TransferSample(bytes:bytes,total:total,speed:Double(parts[4]) ?? 0)
                    let pct=Double(parts[5].trimmingCharacters(in:CharacterSet(charactersIn:" %"))) ?? 0
                    let f=sample.fraction ?? (pct.isFinite ? pct/100 : 0)
                    progress(max(0,min(0.99,f)),sample.detail+(Int64(parts[2])==nil && total != nil ? " · tahmini":""))
                }else{diagnostic=String((diagnostic+parts.joined(separator:"|")+"\n").suffix(12000))}
            }
        }
        p.waitUntilExit()
        try control.check()
        trace?.add("yt-dlp",p.terminationStatus==0 ? "ok":"fail",["exit":Int(p.terminationStatus),"durationMs":Int(-started.timeIntervalSinceNow*1000)])
        guard p.terminationStatus==0 else{
            logDetail("yt-dlp","Çıkış: \(p.terminationStatus), neden: \(p.terminationReason.rawValue)")
            if p.terminationReason == .uncaughtSignal {logDetail("yt-dlp",diagnostic);throw Problem("İndirme motoru sistem tarafından sonlandırıldı.")}
            throw extractorFailure(diagnostic+String(decoding:buffer,as:UTF8.self))
        }
        if let path=reportedPath {
            let file=URL(fileURLWithPath:path,relativeTo:work).standardizedFileURL
            let attrs=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard file.deletingLastPathComponent().resolvingSymlinksInPath().path==work.resolvingSymlinksInPath().path,
                  attrs.isRegularFile==true,attrs.isSymbolicLink != true else{throw Problem("Çıktı yolu doğrulanamadı.")}
            output=try publish(file,file.pathExtension)
        }else{
            let products=try fm.contentsOfDirectory(at:work,includingPropertiesForKeys:nil).filter{$0.deletingPathExtension().lastPathComponent=="video" && $0.pathExtension != "part"}
            guard products.count==1 else{throw Problem("Çıkarıcı tamamlanan dosyanın yolunu belirleyemedi.")}
            output=try publish(products[0],products[0].pathExtension)
        }
    }
    var file=try SavedFile(output)
    file.dimensions=validated?.dimensions;file.quietTail=validated?.quietTail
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

let traceRoot=support.appendingPathComponent("Tanilama",isDirectory:true)
func traceEnabled()->Bool {fm.fileExists(atPath:traceRoot.appendingPathComponent("session").path)}
func traceCommand(_ request:[String:Any]) throws -> Any {
    var body=request;body["root"]=traceRoot.path
    let input=Pipe(),output=Pipe(),proc=Process()
    proc.executableURL=URL(fileURLWithPath:try engine());proc.arguments=["--kelebek-diagnostics"]
    proc.standardInput=input;proc.standardOutput=output;proc.standardError=FileHandle.nullDevice
    let data=try JSONSerialization.data(withJSONObject:body)
    try proc.run();try input.fileHandleForWriting.write(contentsOf:data);try input.fileHandleForWriting.close()
    let reply=output.fileHandleForReading.readDataToEndOfFile();proc.waitUntilExit()
    guard proc.terminationStatus==0 else{throw Problem("Tanılama kaydı okunamadı veya rapor yazılamadı.")}
    return try JSONSerialization.jsonObject(with:reply,options:.fragmentsAllowed)
}
final class MediaTrace {
    let op:String,url:String,start=Date()
    var events=[[String:Any]]()
    init?(_ op:String?,_ url:String){
        guard traceEnabled(),let op=op,UUID(uuidString:op) != nil else{return nil}
        self.op=op;self.url=url
    }
    func configure(_ process:Process){
        var env=ProcessInfo.processInfo.environment
        env["KELEBEK_TRACE_CANDIDATE"]=url;env["KELEBEK_TRACE_OP"]=op;env["KELEBEK_TRACE_ROOT"]=traceRoot.path;process.environment=env
    }
    func add(_ stage:String,_ result:String,_ fields:[String:Any]=[:]){
        var e=fields;e["stage"]=stage;e["result"]=result;e["url"]=url;e["at"]=Date().timeIntervalSince1970
        events.append(e)
    }
    func finish(_ stage:String,_ error:Error?=nil){
        var fields:[String:Any]=["durationMs":Int(-start.timeIntervalSinceNow*1000)]
        if error != nil {
            fields["reason"]=(error as? Problem)?.reason ?? "unknown"
        }
        add(stage,error == nil ? "ok":"fail",fields)
        _=try? traceCommand(["action":"record","op":op,"events":events])
    }
}

// A Safari handoff is a finite, validated VOD plan, never a command or a
// playlist for ffmpeg to fetch. Only the app performs the subsequent GETs.
private final class HLSRequests:NSObject,URLSessionDownloadDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didFinishDownloadingTo location:URL){}
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didWriteData:Int64,
                    totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64){
        if totalBytesWritten>24*1024*1024 {downloadTask.cancel()}
    }
}
private final class HLSRead:@unchecked Sendable {
    let done=DispatchSemaphore(value:0)
    var result:Result<Data,Error> = .failure(Problem("Parça alınamadı.",reason:"network"))
    // Some system resolver configurations only work through the system
    // curl transport. Preserve the same HTTPS, range, origin and CORS checks.
    private static func resolveWithCurl(_ request:URLRequest,_ plan:HLSPlan,_ n:Int,_ origin:URL)throws->Data {
        let destination=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? fm.removeItem(at:destination)}
        let url=plan.url(n)
        var args=["-q","-g","-sS","--proto","=https","--max-time","30","--max-filesize","25165824",
                  "-D","-","-o",destination.path,"-w","\n%{http_code}"]
        for (key,value) in request.allHTTPHeaderFields ?? [:]{args+=["-H",key+": "+value]}
        guard let output=try? run("/usr/bin/curl",args+["--",url.absoluteString]) else{
            throw Problem("Medya sunucusuna ulaşılamadı.",reason:"network")
        }
        let text=String(decoding:output,as:UTF8.self)
        let size=Int64(try destination.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
        guard let code=Int(text.suffix(3)),let http=HTTPURLResponse(url:url,statusCode:code,httpVersion:nil,headerFields:headers(text)),
              plan.accepts(http,index:n,source:origin,size:size) else{
            throw Problem("Parça doğrulanamadı (HTTP "+String(text.suffix(3))+").",reason:Recovery.retryable.contains(Int(text.suffix(3)) ?? 0) ? "network":"partial")
        }
        return try Data(contentsOf:destination)
    }
    init(_ session:URLSession,_ plan:HLSPlan,_ n:Int,_ origin:URL){
        let url=plan.url(n)
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:25)
        request.setValue(origin.absoluteString+"/",forHTTPHeaderField:"Referer")
        if url.host != origin.host || url.port != origin.port {request.setValue(origin.absoluteString,forHTTPHeaderField:"Origin")}
        if let r=plan.span(n){request.setValue("bytes=\(r.start)-\(r.end)",forHTTPHeaderField:"Range")}
        let original=request
        session.downloadTask(with:request){file,response,error in
            if (error as? URLError)?.code == .cannotFindHost {
                DispatchQueue.global(qos:.utility).async {
                    self.result=Result{try Self.resolveWithCurl(original,plan,n,origin)}
                    self.done.signal()
                }
                return
            }
            defer{self.done.signal()}
            self.result=Result {
                guard error==nil,let http=response as? HTTPURLResponse,let file else{throw Problem("Parça bağlantısı kesildi (\((error as NSError?)?.code ?? 0)).",reason:"network")}
                let size=Int64(try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
                guard plan.accepts(http,index:n,source:origin,size:size),
                      http.expectedContentLength<0 || http.expectedContentLength==size else{
                    throw Problem("Parça \(n+1) doğrulanamadı (HTTP \(http.statusCode)).",reason:Recovery.retryable.contains(http.statusCode) ? "network":"partial")
                }
                return try Data(contentsOf:file)
            }
        }.resume()
    }
}
private struct HLSCursor:Codable {
    var next:Int
    var sizes:[Int]
}
func receiveHLS(_ job:Job,_ origin:URL,_ tracks:[String],_ control:TransferControl,
                _ progress:(Double,String)->Void)throws->[Int] {
    let dir=browserTransferFolder(job.id)
    guard try dir.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else{throw Problem("Geçersiz aktarım klasörü.")}
    let plan=try HLSPlan.read(dir,origin:origin)
    guard tracks==plan.tracks.map({$0.ts ? "ts":"mp4"}) else{throw Problem("Aktarım planı değişti.")}
    let checkpoint=dir.appendingPathComponent("checkpoint")
    var cursor=HLSCursor(next:0,sizes:Array(repeating:0,count:tracks.count))
    if fm.fileExists(atPath:checkpoint.path){
        cursor=try JSONDecoder().decode(HLSCursor.self,from:Data(contentsOf:checkpoint))
        guard (0...plan.count).contains(cursor.next),cursor.sizes.count==tracks.count,
              cursor.sizes.allSatisfy({(0...8*1024*1024*1024).contains($0)}) else{throw Problem("Geçersiz devam bilgisi.")}
    }
    var files=[FileHandle]()
    defer{for file in files {try? file.close()}}
    for (i,ext) in tracks.enumerated(){
        let path=dir.appendingPathComponent("\(i)."+ext)
        let fd=Darwin.open(path.path,O_CREAT|O_WRONLY|O_NOFOLLOW,0o600)
        guard fd>=0 else{throw Problem("Aktarım dosyası açılamadı.")}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        files.append(file)
        let saved=UInt64(cursor.sizes[i])
        guard try file.seekToEnd()>=saved else{throw Problem("Kısmi dosya eksik.")}
        try file.truncate(atOffset:saved);try file.seek(toOffset:saved)
    }
    let config=URLSessionConfiguration.ephemeral
    config.httpCookieStorage=nil;config.urlCredentialStorage=nil;config.urlCache=nil
    config.httpMaximumConnectionsPerHost=4
    config.timeoutIntervalForResource=90
    let session=URLSession(configuration:config,delegate:HLSRequests(),delegateQueue:nil)
    defer{session.invalidateAndCancel()}
    var pending=[Int:HLSRead](),meter=RateMeter()
    var bytes=Int64(cursor.sizes.reduce(0,+))
    _=meter.update(bytes,total:nil)
    progress(0.8*Double(cursor.next)/Double(plan.count),"Kelebek devraldı · Safari kapatılabilir")
    for n in cursor.next..<plan.count {
        try control.check()
        for k in n..<min(plan.count,n+4) where pending[k]==nil {pending[k]=HLSRead(session,plan,k,origin)}
        guard let read=pending.removeValue(forKey:n) else{throw Problem("Parça sırası bozuldu.")}
        while read.done.wait(timeout:.now()+0.1) == .timedOut {try control.check()}
        try control.check()
        let data=try read.result.get()
        let i=n<plan.tracks[0].urls.count ? 0:1
        bytes+=Int64(data.count)
        guard bytes<=8*1024*1024*1024 else{throw Problem("Safari aktarımı 8 GiB sınırına ulaştı.")}
        try files[i].write(contentsOf:data)
        cursor.sizes[i]+=data.count;cursor.next=n+1
        try JSONEncoder().encode(cursor).write(to:checkpoint,options:.atomic)
        let estimate=cursor.next>=2 ? bytes*Int64(plan.count)/Int64(cursor.next):nil
        let detail=meter.update(bytes,total:estimate).detail.replacingOccurrences(of:" / ",with:" / ≈")
        progress(0.8*Double(cursor.next)/Double(plan.count),"\(cursor.next)/\(plan.count) parça · "+detail)
    }
    return cursor.sizes
}

// Opt-in, system-managed offline packages. Keep portable MKV/MP4 as the
// default and retain exact-segment acquisition for ambiguous audio groups.
private final class OfflineMovie:NSObject,AVAssetDownloadDelegate,@unchecked Sendable {
    private let done=DispatchSemaphore(value:0)
    private var location:URL?
    private var successful=false
    func urlSession(_ session:URLSession,assetDownloadTask task:AVAssetDownloadTask,willDownloadTo url:URL){location=url}
    func urlSession(_ session:URLSession,assetDownloadTask task:AVAssetDownloadTask,didFinishDownloadingTo url:URL){location=url}
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?){
        successful=error==nil
        done.signal()
    }
    static func fetch(_ job:Job,_ origin:URL,_ control:TransferControl,_ progress:(Double,String)->Void)throws->SavedFile? {
        let plan=try HLSPlan.read(browserTransferFolder(job.id),origin:origin)
        guard let first=plan.tracks.first,let url=first.playlist,let duration=job.expectedDuration,
              plan.tracks.count==1 || first.language != nil else{return nil}
        let asset=AVURLAsset(url:url,options:[AVURLAssetHTTPCookiesKey:[HTTPCookie]()])
        let config=AVAssetDownloadConfiguration(asset:asset,title:job.title)
        if let h=job.expectedHeight,h>0 {
            let predicate=AVAssetVariantQualifier.predicate(forPresentationHeight:CGFloat(h),operatorType:.equalTo)
            config.primaryContentConfiguration.variantQualifiers=[AVAssetVariantQualifier(predicate:predicate)]
        }
        if let language=first.language {
            guard let group=asset.mediaSelectionGroup(forMediaCharacteristic:.audible),
                  let selection=asset.preferredMediaSelection.mutableCopy() as? AVMutableMediaSelection,
                  let option=group.options.first(where:{$0.extendedLanguageTag?.lowercased()==language.lowercased()}) else{return nil}
            selection.select(option,in:group)
            config.primaryContentConfiguration.mediaSelections=[selection]
        }
        try control.check()
        let delegate=OfflineMovie()
        let settings=URLSessionConfiguration.background(withIdentifier:"tr.kelebek.indir.offline."+job.id.uuidString)
        settings.isDiscretionary=false;settings.httpCookieStorage=nil;settings.urlCredentialStorage=nil
        settings.httpShouldSetCookies=false
        let queue=OperationQueue();queue.maxConcurrentOperationCount=1
        let session=AVAssetDownloadURLSession(configuration:settings,assetDownloadDelegate:delegate,delegateQueue:queue)
        defer{session.finishTasksAndInvalidate()}
        let task=session.makeAssetDownloadTask(downloadConfiguration:config)
        task.resume()
        var meter=RateMeter(),last=Date(),previous:Int64=0
        var stopping=false
        while delegate.done.wait(timeout:.now()+0.4) == .timedOut {
            if stopping {continue}
            if (try? control.check())==nil || Date().timeIntervalSince(last)>90 {
                stopping=true;task.cancel();continue
            }
            let bytes=max(0,task.countOfBytesReceived)
            let f=task.progress.fractionCompleted
            if bytes>previous {previous=bytes;last=Date()}
            let estimate=f>0.001 && f<=1 && bytes>0 ? Int64(min(1e18,Double(bytes)/f)):nil
            let sample=meter.update(bytes,total:estimate)
            progress(f.isFinite ? max(0,min(0.99,f)):0,"Apple çevrimdışı · "+sample.detail.replacingOccurrences(of:" / ",with:" / ≈"))
        }
        guard let package=delegate.location,package.isFileURL,package.pathExtension=="movpkg" else{try control.check();return nil}
        var keep=false
        defer{if !keep {try? fm.removeItem(at:package)}}
        try control.check()
        let local=AVURLAsset(url:package)
        guard delegate.successful,local.assetCache?.isPlayableOffline==true,local.isPlayable,!local.hasProtectedContent,
              abs(local.duration.seconds-duration)<3,let video=local.tracks(withMediaType:.video).first,
              video.naturalSize.height>0, (job.expectedHeight ?? 0)==0 || Int(video.naturalSize.height)==job.expectedHeight,
              job.expectsAudio != true || !local.tracks(withMediaType:.audio).isEmpty else{return nil}
        var output=try SavedFile(package)
        let files=fm.enumerator(at:package,includingPropertiesForKeys:[.fileSizeKey])
        var size:Int64=0
        while let file=files?.nextObject() as? URL {size+=Int64((try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)}
        guard size>0 else{return nil}
        output.bytes=size
        output.dimensions="\(Int(video.naturalSize.width))×\(Int(video.naturalSize.height))"
        keep=true
        return output
    }
}
