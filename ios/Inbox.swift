import Foundation
import CryptoKit

// One atomic file per distinct link. Only the app consumes these files.
enum Inbox {
    static let group = "group.tr.kelebek.indir.mobile"
    static let fm=FileManager.default
    static func folder() throws -> URL {
        guard let root=fm.containerURL(forSecurityApplicationGroupIdentifier:group) else {
            throw Problem("Kelebek için ortak uygulama grubu etkin değil.")
        }
        let dir=root.appendingPathComponent("Inbox",isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        return dir
    }
    static func canonical(_ url:URL)->URL {
        let parts=url.pathComponents
        guard url.scheme=="https",url.port==nil,SocialLink.site(url) == .instagram,
              let i=parts.firstIndex(where:{["reel","reels","p","tv"].contains($0)}),
              i+1<parts.count,parts[i+1].range(of:#"^[A-Za-z0-9_-]{1,64}$"#,options:.regularExpression) != nil else{return url}
        let kind=parts[i]=="reels" ? "reel":parts[i]
        return URL(string:"https://www.instagram.com/"+kind+"/"+parts[i+1]+"/") ?? url
    }
    private struct DirectLink:Codable {let url:URL;let origin:String}
    private static func linkFile(_ url:URL)throws->URL {
        let id=SHA256.hash(data:Data(url.absoluteString.utf8)).map{String(format:"%02x",$0)}.joined()
        return try folder().appendingPathComponent(id+".link")
    }
    static func playerRoot(_ raw:String?) -> String? {
        guard let raw,let url=try? checked(raw),url.scheme=="https",let host=url.host,
              !host.isEmpty,url.port==nil,url.user==nil,url.password==nil,
              raw=="https://"+host else{return nil}
        return raw+"/"
    }
    static func playerOrigin(for url:URL)->String? {
        guard let data=try? Data(contentsOf:linkFile(url)),
              let entry=try? JSONDecoder().decode(DirectLink.self,from:data),
              entry.url==url,playerRoot(entry.origin) != nil else{return nil}
        return entry.origin
    }
    static func submit(_ raw:String,playerOrigin:String?=nil) throws {
        let u=canonical(try SocialLink.input(raw))
        guard u.scheme=="https" else {throw Problem("Güvenli bir HTTPS bağlantısı seçin.")}
        var data=Data(u.absoluteString.utf8)
        if let origin=playerOrigin,playerRoot(origin) != nil,SocialLink.site(u)==nil,
           ["mp4","mov","m4v"].contains(u.pathExtension.lowercased()) {
            data=try JSONEncoder().encode(DirectLink(url:u,origin:origin))
        }
        try data.write(to:try linkFile(u),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    static func pending()->[(URL,URL)] {
        guard let root=try? folder(),let files=try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) else{return []}
        return files.sorted{$0.lastPathComponent<$1.lastPathComponent}.compactMap { path in
            guard path.pathExtension=="link",let raw=try? String(contentsOf:path,encoding:.utf8),
                  let u=try? checked((try? JSONDecoder().decode(DirectLink.self,from:Data(raw.utf8)))?.url.absoluteString ?? raw),u.scheme=="https" else{return nil}
            return (path,canonical(u))
        }
    }
}

// Safari writes one transaction per job. Only a committed directory is visible to the app.
struct SafariVOD:Codable {
    let id:UUID
    let origin:URL
    let tracks:Int
    let height:Int
    let duration:Double
    private static let writer=NSLock()
    var plan:Bool?
    var lastTrack:Int?
    var lastLength:Int?
    var index=0
    var sizes:[UInt64]=[0,0]
    static func directory(_ id:UUID,ready:Bool)throws ->URL {
        try Inbox.folder().appendingPathComponent(id.uuidString+(ready ? ".ready":".partial"),isDirectory:true)
    }
    static func handle(_ message:[String:Any])throws -> [String:Any] {
        writer.lock()
        defer {writer.unlock()}
        let bad=Problem("Safari video aktarımı eksik veya sırası hatalı.")
        guard let raw=message["jobId"] as? String,let id=UUID(uuidString:raw),
              let origin=try? checked(message["origin"] as? String ?? ""),origin.scheme=="https",
              let action=message["action"] as? String else{throw bad}
        let dir=try directory(id,ready:false),ready=try directory(id,ready:true)
        let metadata=dir.appendingPathComponent("info.json")
        let fm=FileManager.default
        let ok:[String:Any]=["ok":true,"jobId":raw]
        if action=="browser-hls-begin" {
            guard let types=message["tracks"] as? [String],(1...2).contains(types.count),types.allSatisfy({$0=="mp4"}) else{
                throw Problem("Bu akış iPhone’da desteklenmiyor. Şifresiz parçalı MP4 gerekli.")
            }
            guard let height=message["height"] as? Int,(0...16384).contains(height),
                  let duration=message["duration"] as? Double,duration>0,duration<86400,
                  !fm.fileExists(atPath:ready.path),!fm.fileExists(atPath:dir.path) else{throw bad}
            try fm.createDirectory(at:dir,withIntermediateDirectories:false)
            let state=SafariVOD(id:id,origin:origin,tracks:types.count,height:height,duration:duration,plan:message["plan"] as? Bool)
            try JSONEncoder().encode(state).write(to:metadata,options:.atomic)
            return ok
        }
        if action=="browser-hls-abort" {
            if fm.fileExists(atPath:dir.path) {try fm.removeItem(at:dir)}
            return ok
        }
        var state=try JSONDecoder().decode(Self.self,from:Data(contentsOf:metadata))
        guard state.origin==origin,let index=message["index"] as? Int,index>=0 else{throw bad}
        if action=="browser-hls-commit" {
            guard index==state.index,state.sizes.prefix(state.tracks).allSatisfy({$0>0}) else{throw bad}
            if state.plan==true {
                guard state.sizes[0]<=8*1024*1024 else{throw bad}
                _=try HLSPlan.read(dir,origin:origin)
            }
            try fm.moveItem(at:dir,to:ready)
            return ok
        }
        guard action=="browser-hls-chunk",let track=message["track"] as? Int,(0..<state.tracks).contains(track),
              (track==0 ? state.sizes[1]==0 : state.sizes[0]>0),
              let base64=message["data"] as? String,base64.utf8.count<=262144,
              let bytes=Data(base64Encoded:base64),(1...196608).contains(bytes.count) else{throw bad}
        let part=dir.appendingPathComponent(String(track))
        // Only acknowledge a replay of the exact last durable block.
        if index==state.index-1 {
            guard state.lastTrack==track,state.lastLength==bytes.count,
                  state.sizes[track]>=UInt64(bytes.count) else{throw bad}
            let previous=try FileHandle(forReadingFrom:part)
            defer {try? previous.close()}
            guard try previous.seekToEnd()==state.sizes[track] else{throw bad}
            try previous.seek(toOffset:state.sizes[track]-UInt64(bytes.count))
            guard try previous.read(upToCount:bytes.count)==bytes else{throw bad}
            return ok
        }
        guard index==state.index else{throw bad}
        if state.sizes[track]==0 {
            guard fm.createFile(atPath:part.path,contents:nil) else{throw bad}
        }
        let file=try FileHandle(forWritingTo:part)
        defer {try? file.close()}
        guard try file.seekToEnd()==state.sizes[track] else{throw bad}
        try file.write(contentsOf:bytes)
        state.sizes[track]+=UInt64(bytes.count)
        state.lastTrack=track
        state.lastLength=bytes.count
        state.index+=1
        try JSONEncoder().encode(state).write(to:metadata,options:.atomic)
        return ok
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
