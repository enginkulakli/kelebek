import Foundation

struct Problem: LocalizedError {
    let message: String
    let reason: String
    init(_ message: String, reason: String = "unknown") { self.message = message; self.reason = reason }
    var errorDescription: String? { message }
}
struct Format: Codable, Hashable { let id, label: String }
func checked(_ s:String) throws -> URL {
    guard s.utf8.count <= 16384, let u=URL(string:s), ["http","https"].contains(u.scheme?.lowercased() ?? ""), u.host != nil, u.user == nil, u.password == nil else { throw Problem("Geçerli bir HTTP veya HTTPS bağlantısı girin.") }
    return u
}
enum ThreadsPost {
    static func code(_ u:URL)->String? {
        guard SocialLink.site(u) == .threads else{return nil}
        let parts=u.pathComponents
        guard let i=parts.firstIndex(where:{["post","t","video"].contains($0)}),i+1<parts.count,
              parts[i+1].range(of:#"^[A-Za-z0-9_-]{1,100}$"#,options:.regularExpression) != nil else{return nil}
        return parts[i+1]
    }
    static func mediaURL(_ s:String)->URL? {
        guard let u=try? checked(s),u.scheme=="https",
              let host=u.host?.lowercased(),host.hasSuffix(".cdninstagram.com") || host.hasSuffix(".fbcdn.net"),
              u.pathExtension.lowercased()=="mp4" else{return nil}
        return u
    }
    static func videos(_ html:String,_ code:String,embedded:Bool=false)throws -> [URL] {
        var videos=[URL]()
        var restricted=false
        func visit(_ value:Any,_ depth:Int){
            guard depth<64,videos.count<32 else{return}
            if let list=value as? [Any] {for x in list{visit(x,depth+1)};return}
            guard let obj=value as? [String:Any] else{return}
            guard (obj["code"] as? String ?? obj["shortcode"] as? String) == code else{for x in obj.values{visit(x,depth+1)};return}
            if obj["has_drm"] as? Bool == true || obj["is_private"] as? Bool == true {restricted=true;return}
            for media in (obj["carousel_media"] as? [[String:Any]]) ?? [obj] {
                if media["has_drm"] as? Bool == true {restricted=true;continue}
                var versions=media["video_versions"] as? [[String:Any]] ?? []
                if let direct=media["video_url"] as? String {versions.append(["url":direct])}
                var best:URL?,area = -1.0
                for v in versions {
                    guard let s=v["url"] as? String,let u=mediaURL(s),v["has_drm"] as? Bool != true else{if v["has_drm"] as? Bool == true {restricted=true};continue}
                    let size=(v["height"] as? Double ?? 0)*(v["width"] as? Double ?? 0)
                    if size>area {best=u;area=size}
                }
                if let u=best,!videos.contains(u){videos.append(u)}
            }
        }
        let regex=try NSRegularExpression(pattern:#"(?is)<script\b[^>]*>(.*?)</script>"#)
        for m in regex.matches(in:html,range:NSRange(html.startIndex...,in:html)) {
            guard let r=Range(m.range(at:1),in:html),html[r].contains("video_versions") || html[r].contains("video_url") || html[r].contains("has_drm"),
                  let obj=try? JSONSerialization.jsonObject(with:Data(html[r].utf8)) else{continue}
            visit(obj,0)
            if restricted {throw Problem("Bu gönderide erişim veya DRM kısıtlaması var.",reason:"drm")}
            if !videos.isEmpty{break}
        }
        if videos.isEmpty {
            // Read explicit preview metadata only. A normal feed may also contain replies.
            let tags=try NSRegularExpression(pattern:#"(?is)<(?:meta|video)\b[^>]*>"#)
            let attr=try NSRegularExpression(pattern:#"(?is)\s(property|content|src)\s*=\s*["']([^"']+)["']"#)
            for m in tags.matches(in:html,range:NSRange(html.startIndex...,in:html)) {
                guard let r=Range(m.range,in:html) else{continue}
                let tag=String(html[r])
                var attrs=[String:String]()
                for field in attr.matches(in:tag,range:NSRange(tag.startIndex...,in:tag)){
                    guard let k=Range(field.range(at:1),in:tag),let v=Range(field.range(at:2),in:tag) else{continue}
                    attrs[tag[k].lowercased()]=String(tag[v])
                }
                let preview=["og:video","og:video:url","og:video:secure_url"].contains(attrs["property"] ?? "")
                let source=preview ? attrs["content"] : (embedded && tag.lowercased().hasPrefix("<video") ? attrs["src"]:nil)
                if let src=source,let url=mediaURL(src.replacingOccurrences(of:"&amp;",with:"&")),!videos.contains(url){
                    videos.append(url)
                }
            }
        }
        return videos
    }
}

// Keep network progress separate from validation and final publication.
struct TransferSample: Codable, Equatable {
    var bytes: Int64
    var total: Int64?
    var speed: Double
    var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return min(1, max(0, Double(bytes) / Double(total)))
    }
    var remaining: Int? {
        guard let total, total >= bytes, speed.isFinite, speed > 0 else { return nil }
        let seconds = ceil(Double(total - bytes) / speed)
        return seconds < 31_536_000 ? Int(seconds) : nil
    }
    static func amount(_ value: Double) -> String {
        if value >= 1_000_000 { return String(format: "%.2f MB", value/1_000_000) }
        return String(format: "%.1f KB", value/1_000)
    }
    var detail: String {
        var s = Self.amount(Double(bytes))
        if let total, total > 0 { s += " / " + Self.amount(Double(total)) }
        if speed.isFinite && speed >= 0 { s += " · " + Self.amount(speed) + "/s" }
        if let remaining { s += " · Kalan " + String(format:"%02d:%02d",remaining/60,remaining%60) }
        return s
    }
}

struct RateMeter {
    private var samples: [(TimeInterval, Int64)] = []
    mutating func update(_ bytes: Int64, total: Int64?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TransferSample {
        if let last=samples.last, bytes < last.1 || now < last.0 || now-last.0 > 5 { samples.removeAll() }
        samples.append((now, bytes))
        while samples.count > 2 && samples[1].0 <= now-2 { samples.removeFirst() }
        let (time, initial) = samples[0]
        let speed = now-time >= 0.05 ? Double(bytes-initial)/(now-time) : 0
        return TransferSample(bytes: bytes, total: total.flatMap { $0 >= bytes && $0 > 0 ? $0 : nil }, speed: speed)
    }
}

enum Recovery {
    static let retryable = Set([408,429,500,502,503,504])
    static let delays = [1, 2]
    static func complete(status:Int, headers:[String:String], size:Int64, start:Int64) -> Bool {
        guard size > 0, start >= 0, size >= start else {return false}
        if let length=headers["content-length"].flatMap(Int64.init), length != size-start {return false}
        if status == 200 {return start == 0 && headers["content-range"] == nil}
        return status == 206 && headers["content-range"]?.lowercased() == "bytes \(start)-\(size-1)/\(size)"
    }
}

enum SocialLink: String, CaseIterable {
    case threads = "Threads", instagram = "Instagram", youtube = "YouTube"
    case facebook = "Facebook", tiktok = "TikTok", x = "X"
    var domains:[String] {
        switch self {
        case .threads: return ["threads.com","threads.net"]
        case .instagram: return ["instagram.com","instagr.am"]
        case .youtube: return ["youtube.com","youtu.be","youtube-nocookie.com"]
        case .facebook: return ["facebook.com","fb.watch","fb.com"]
        case .tiktok: return ["tiktok.com"]
        case .x: return ["x.com","twitter.com","t.co"]
        }
    }
    static func site(_ url: URL) -> Self? {
        guard let host=url.host?.lowercased() else {return nil}
        return allCases.first { site in site.domains.contains {host == $0 || host.hasSuffix("."+$0)} }
    }
    static func input(_ text:String) throws -> URL {
        let raw=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !raw.isEmpty else {throw Problem("Bir video bağlantısı girin.")}
        if !raw.contains(where:{$0.isWhitespace}),let url=try? checked(raw) {return url}
        let pattern=try NSRegularExpression(pattern:#"https?://[^\s<>"“”]+"#,options:.caseInsensitive)
        guard let hit=pattern.firstMatch(in:raw,range:NSRange(raw.startIndex...,in:raw)),let r=Range(hit.range,in:raw) else {
            throw Problem("Paylaşımda geçerli bağlantı bulunamadı.")
        }
        return try checked(String(raw[r]).trimmingCharacters(in:CharacterSet(charactersIn:"),.！!…")))
    }
    static func isShort(_ url: URL) -> Bool {
        let host=url.host?.lowercased() ?? ""
        return ["t.co","fb.watch","vm.tiktok.com","vt.tiktok.com","instagr.am","www.fb.watch"].contains(host)
            || (site(url) != nil && (url.path.hasPrefix("/share/") || url.path.hasPrefix("/t/") && site(url) != .threads))
    }
    static func normalized(_ u:URL) -> URL {
        guard let site=site(u), u.scheme == "https", u.port == nil else {return u}
        if site == .threads, let code=ThreadsPost.code(u) {
            let user=u.pathComponents.dropFirst().first ?? ""
            let path=user.hasPrefix("@") && user.range(of:#"^@[a-zA-Z0-9._-]+$"#,options:.regularExpression) != nil ? user+"/post/" : "t/"
            return URL(string:"https://www.threads.com/"+path+code) ?? u
        }
        return u
    }
    func acceptsMedia(_ u:URL) -> Bool {
        guard let h=u.host?.lowercased(),u.scheme=="https",u.port==nil,u.user==nil,u.password==nil else{return false}
        let cdns:[String]
        switch self {
        case .threads,.instagram,.facebook: cdns=["cdninstagram.com","fbcdn.net"]
        case .youtube: cdns=["googlevideo.com"]
        case .x: cdns=["twimg.com"]
        case .tiktok: cdns=["tiktokcdn.com","tiktokv.com","tiktokcdn-us.com"]
        }
        return (domains+cdns).contains {h == $0 || h.hasSuffix("."+$0)}
    }
}

// No scraping of the surrounding feed. Only the page's explicit video metadata.
struct MediaChoice: Hashable, Identifiable {
    let url:URL
    let label:String
    let height:Int
    var audioURL:URL? = nil
    var id:URL {url}
    static func previews(_ html:String, site:SocialLink) throws -> [MediaChoice] {
        let tags=try NSRegularExpression(pattern:#"(?is)<meta\b[^>]{1,20000}>"#)
        let attributes=try NSRegularExpression(pattern:#"(?is)\s(property|name|content)\s*=\s*["']([^"']+)["']"#)
        var output=[MediaChoice]()
        var height=0
        for m in tags.matches(in:html,range:NSRange(html.startIndex...,in:html)) {
            guard let r=Range(m.range,in:html) else{continue}
            let tag=String(html[r])
            var fields=[String:String]()
            for a in attributes.matches(in:tag,range:NSRange(tag.startIndex...,in:tag)) {
                if let k=Range(a.range(at:1),in:tag),let v=Range(a.range(at:2),in:tag){
                    fields[tag[k].lowercased()]=String(tag[v])
                }
            }
            let key=(fields["property"] ?? fields["name"] ?? "").lowercased()
            guard let value=fields["content"] else{continue}
            if key=="og:video:height",let h=Int(value), (1...16384).contains(h) {
                height=h
                if let last=output.last, last.height==0 {output[output.count-1]=MediaChoice(url:last.url,label:"\(h)p",height:h);height=0}
                continue
            }
            guard ["og:video","og:video:url","og:video:secure_url","twitter:player:stream"].contains(key),
                  let u=try? checked(value.replacingOccurrences(of:"&amp;",with:"&")),site.acceptsMedia(u),
                  ["mp4","mov","m4v"].contains(u.pathExtension.lowercased()), !output.contains(where:{$0.url==u}) else{continue}
            output.append(MediaChoice(url:u,label:height>0 ? "\(height)p":"Video \(output.count+1)",height:height))
            height=0
        }
        return output.sorted{$0.height>$1.height}
    }
}

struct HLSPlan:Codable {
    struct Span:Codable {
        let start,end:Int64
        var valid:Bool {start>=0 && end>=start && end<9007199254740992 && end-start<24*1024*1024}
    }
    struct Track:Codable {let ts:Bool;let urls:[URL];let ranges:[Span?]?
        var playlist:URL?
        var language:String?
        var expectsAudio:Bool?
    }
    func span(_ n:Int)->Span? {
        let k=tracks[0].urls.count
        return n<k ? tracks[0].ranges?[n]:tracks[1].ranges?[n-k]
    }
    func accepts(_ http:HTTPURLResponse,index:Int,source:URL,size:Int64)->Bool {
        let target=url(index)
        guard http.url==target,size>0,size<=24*1024*1024 else{return false}
        if target.host != source.host || target.port != source.port {
            let allow=http.value(forHTTPHeaderField:"Access-Control-Allow-Origin")
            guard allow=="*" || allow==source.absoluteString else{return false}
        }
        if let r=span(index){
            return http.statusCode==206 && size==r.end-r.start+1 &&
                http.value(forHTTPHeaderField:"Content-Range")?.hasPrefix("bytes \(r.start)-\(r.end)/")==true
        }
        return http.statusCode==200 && http.value(forHTTPHeaderField:"Content-Range")==nil
    }
    let tracks:[Track]
    var count:Int {tracks.reduce(0){$0+$1.urls.count}}
    static func read(_ dir:URL,origin:URL)throws->Self {
        let tracks=try JSONDecoder().decode([Track].self,from:Data(contentsOf:dir.appendingPathComponent("0")))
        guard (1...2).contains(tracks.count),tracks.allSatisfy({ track in
            if let ranges=track.ranges {
                guard ranges.count==track.urls.count,ranges.allSatisfy({$0?.valid ?? true}) else{return false}
            }
            return (1...10000).contains(track.urls.count) && (track.urls+[track.playlist].compactMap{$0}).allSatisfy{
                $0.scheme=="https" && (($0.host==origin.host && $0.port==origin.port) ||
                    ($0.port==nil && $0.host?.range(of:#"(?i)\.(?!local$|internal$|localhost$)[a-z]{2,}$"#,options:.regularExpression) != nil)) &&
                $0.user==nil && $0.password==nil && $0.absoluteString.utf8.count<=16384
            }
        }) else{throw Problem("Geçersiz medya listesi.")}
        return Self(tracks:tracks)
    }
    func url(_ n:Int)->URL {
        n<tracks[0].urls.count ? tracks[0].urls[n]:tracks[1].urls[n-tracks[0].urls.count]
    }
}
