import Foundation
import WebKit

private final class Redirects:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        guard let url=request.url, url.scheme=="https",url.user==nil,url.password==nil,url.port==nil,
              let site=task.originalRequest?.url.flatMap({SocialLink.site($0) ?? (SocialLink.youtube.acceptsMedia($0) ? .youtube:nil)}),
              SocialLink.site(url)==site || site.acceptsMedia(url) || task.originalRequest?.url?.host=="t.co" && SocialLink.site(url) != nil
        else {completionHandler(nil);return}
        completionHandler(request)
    }
}

enum Resolver {
    static func request(_ url:URL,source:URL?=nil)->URLRequest {
        var request=URLRequest(url:url)
        let site=SocialLink.site(source ?? url)
        if site == .youtube || site == .instagram {
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",forHTTPHeaderField:"User-Agent")
            if source != nil,site?.acceptsMedia(url)==true {
                request.setValue(site == .youtube ? "https://www.youtube.com/" : "https://www.instagram.com/",forHTTPHeaderField:"Referer")
            }
        }
        return request
    }

    // Deduplicate only after both tracks have passed the range check.
    static func verifiedYouTube(_ candidates:[MediaChoice],probe:(URL) async throws ->Int) async throws ->[MediaChoice] {
        var results=[MediaChoice]()
        var status=[URL:Int]()
        for choice in candidates.sorted(by:{$0.height>$1.height}) {
            try Task.checkCancellation()
            if choice.height>0 && results.contains(where:{$0.height==choice.height}) {continue}
            var valid=true
            for url in [choice.url,choice.audioURL].compactMap({$0}) {
                if status[url]==nil {
                    do {status[url]=try await probe(url)}
                    catch {try Task.checkCancellation();status[url]=0}
                }
                if ![200,206].contains(status[url] ?? 0) {valid=false;break}
            }
            if valid {results.append(choice)}
        }
        guard !results.isEmpty else {
            if status.values.contains(403) {throw Problem("YouTube indirme isteğini reddetti (HTTP 403). Erişilebilir MP4 bulunamadı.",reason:"forbidden")}
            throw Problem(candidates.isEmpty ? "YouTube bu video için doğrudan MP4 adresi sunmadı." : "YouTube medya isteğini doğrulamadı. Kaliteleri yeniden getirin.")
        }
        return results
    }

    static var playlistHint:Problem {Problem("HLS için videoyu Safari’de yeniden oynatın ve Kelebek uzantısında kaliteyi seçip İndir’e dokunun. Eski bağlantıyı listeden kaldırabilirsiniz.")}
    static func resolve(_ raw:String) async throws -> [MediaChoice] {
        let url=SocialLink.normalized(Inbox.canonical(try SocialLink.input(raw)))
        guard url.scheme=="https" else {throw Problem("HTTPS bağlantısı gerekli.")}
        let ext=url.pathExtension.lowercased()
        if ["mp4","mov","m4v"].contains(ext) {return [MediaChoice(url:url,label:"Özgün kalite",height:0)]}
        if ext=="m3u8" {throw playlistHint}
        if ["mpd","webm"].contains(ext) {
            throw Problem("Bu akışın Dosyalar’a aktarımı için Mac sürümünü kullanın.")
        }
        guard let site=SocialLink.site(url) else {
            // Extensionless progressive media may have a signed query.
            var request=URLRequest(url:url,timeoutInterval:12)
            request.httpMethod="HEAD"
            let session=URLSession(configuration:.ephemeral)
            defer {session.finishTasksAndInvalidate()}
            let (_,response)=try await session.data(for:request)
            if response.mimeType?.lowercased().contains("mpegurl")==true ||
                (url.path.lowercased().contains("/hls/") && response.mimeType?.hasPrefix("video/") != true) {throw playlistHint}
            guard let http=response as? HTTPURLResponse,http.statusCode==200,
                  ["video/mp4","video/quicktime","video/x-m4v"].contains(response.mimeType ?? ""),
                  response.url?.scheme=="https" else {throw Problem("Doğrudan bir MP4, MOV veya M4V bağlantısı seçin.")}
            return [MediaChoice(url:url,label:"Özgün kalite",height:0)]
        }
        let cfg=URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies=false
        cfg.urlCredentialStorage=nil
        cfg.timeoutIntervalForRequest=18
        let session=URLSession(configuration:cfg,delegate:Redirects(),delegateQueue:nil)
        defer {session.invalidateAndCancel()}
        var resolved=url
        func page(_ url:URL,embed:Bool) async throws -> [MediaChoice] {
            let (stream,response)=try await session.bytes(for:Self.request(url))
            guard let http=response as? HTTPURLResponse,let final=http.url, (200...299).contains(http.statusCode) else{
                throw Problem("\(site.rawValue) gönderiye erişim vermedi. Herkese açık bağlantıyı kontrol edin.")
            }
            if ["video/mp4","video/quicktime"].contains(response.mimeType ?? ""),site.acceptsMedia(final) {
                return [MediaChoice(url:final,label:"Özgün kalite",height:0)]
            }
            guard let host=SocialLink.site(final),http.expectedContentLength<=16_777_216 else{throw Problem("Gönderi doğrulanamadı.")}
            resolved=final
            var data=Data()
            for try await byte in stream {
                guard data.count<16_777_216 else{throw Problem("Gönderi boyut sınırını aşıyor.")}
                data.append(byte)
            }
            let html=String(decoding:data,as:UTF8.self)
            if host == .threads,let code=ThreadsPost.code(final) ?? ThreadsPost.code(url) {
                let urls=try ThreadsPost.videos(html,code,embedded:embed)
                return urls.enumerated().map{MediaChoice(url:$0.element,label:"Video \($0.offset+1) · En iyi MP4",height:0)}
            }
            if host == .instagram {
                if let requested=ProgressiveMedia.identifier(url,host), ProgressiveMedia.identifier(final,host) != requested {return []}
                let parts=final.pathComponents
                if let i=parts.firstIndex(where:{["reel","reels","p","tv"].contains($0)}),i+1<parts.count {
                    if embed, parts[i+1]==ProgressiveMedia.identifier(url,host) {
                        let items=try ProgressiveMedia.instagramEmbed(html,id:parts[i+1])
                        if !items.isEmpty {return items}
                    }
                    let urls=try ThreadsPost.videos(html,parts[i+1],embedded:embed)
                    if !urls.isEmpty {return urls.enumerated().map{MediaChoice(url:$0.element,label:"Video \($0.offset+1) · MP4",height:0)}}
                }
            }
            let streams=try ProgressiveMedia.choices(html, url:final, site:host)
            if !streams.isEmpty {return streams}
            return try MediaChoice.previews(html,site:host)
        }
        var choices=[MediaChoice]()
        #if KELEBEK_ENGINE
        if site == .youtube, let id=ProgressiveMedia.identifier(url,site) {
            choices=await BundledYouTube.extract(id)
            try Task.checkCancellation()
        }
        #endif
        do {if choices.isEmpty {choices=try await page(url,embed:false)}}
        catch let e as Problem where site == .instagram && e.reason=="unknown" && ProgressiveMedia.identifier(url,site) != nil {
            // An Instagram login redirect can leave the public embed available.
            resolved=url
        }
        if choices.isEmpty,site == .threads,let code=ThreadsPost.code(url) {
            let pageView=await RenderedPost(code:code)
            let rendered=await pageView.load(url)
            withExtendedLifetime(pageView){}
            choices=rendered.enumerated().map{MediaChoice(url:$0.element,label:"Video \($0.offset+1) · Oynatıcı",height:0)}
            if choices.isEmpty {choices=try await page(url.appendingPathComponent("embed"),embed:true)}
        }
        if choices.isEmpty,site == .instagram,let id=ProgressiveMedia.identifier(url,site),
           !id.isEmpty, SocialLink.site(resolved)==site {
            let original=resolved
            do {choices=try await page(url.appendingPathComponent("embed/"),embed:true)}
            catch let error as Problem where ["drm","restricted"].contains(error.reason) {throw error}
            catch {try Task.checkCancellation()}
            resolved=original
        }
        if choices.isEmpty,let host=SocialLink.site(resolved),[.instagram,.facebook,.x].contains(host),
           let id=ProgressiveMedia.identifier(resolved,host),!id.isEmpty {
            let player=await PublicPlayer(site:host,id:id)
            choices=await player.resolve(resolved)
        }
        if site == .youtube {
            return try await verifiedYouTube(choices) { media in
                var probe=Self.request(media,source:url)
                probe.setValue("bytes=0-1023",forHTTPHeaderField:"Range")
                let (bytes,response)=try await session.bytes(for:probe)
                defer {bytes.task.cancel()}
                let status=(response as? HTTPURLResponse)?.statusCode ?? 0
                guard [200,206].contains(status) else{return status}
                guard ["video/mp4","audio/mp4","application/octet-stream"].contains(response.mimeType ?? ""),
                      let final=response.url,SocialLink.youtube.acceptsMedia(final) else{return 0}
                var prefix=[UInt8]()
                for try await byte in bytes.prefix(8) {prefix.append(byte)}
                return prefix.count==8 && ["ftyp","styp"].contains(String(decoding:prefix.suffix(4),as:UTF8.self)) ? status:0
            }
        }
        if choices.isEmpty,site == .instagram {
            throw Problem("Instagram bu gönderinin video dosyasını paylaşmadı. Safari’de Reel’i oynatıp Kelebek menüsünde varsa doğrudan videoyu seçin.")
        }
        guard !choices.isEmpty else{
            throw Problem("\(site.rawValue) doğrudan indirilebilir video sunmadı. Oturum, DRM veya ayrı ses ve görüntü gerektiren içerikler iPhone’da desteklenmiyor.")
        }
        return choices
    }
}

// Public progressive media only. Match the requested ID, never an unrelated
// player in a recommendation. Do not execute page scripts or decipher URLs.
enum ProgressiveMedia {
    private typealias Object = [String:Any]

    static func identifier(_ url:URL, _ site:SocialLink) -> String? {
        let parts=url.pathComponents
        let query=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems
        func after(_ keys:Set<String>)->String? {
            guard let i=parts.firstIndex(where:keys.contains),i+1<parts.count else{return nil}
            return parts[i+1]
        }
        switch site {
        case .youtube:
            if url.host=="youtu.be" {return parts.dropFirst().first}
            return query?.first{$0.name=="v"}?.value ?? after(["shorts","embed","live"])
        case .facebook:return query?.first{$0.name=="v"}?.value ?? after(["reel","videos","video"])
        case .instagram:return after(["p","reel","reels","tv"])
        case .x:return after(["status","statuses"])
        case .tiktok:return after(["video"])
        default:return nil
        }
    }

    // Polaris places a JSON-encoded string inside a ServerJS call.
    // Decode only the literal, never evaluate the surrounding JavaScript.
    static func instagramEmbed(_ html:String,id:String)throws->[MediaChoice] {
        let marker=try NSRegularExpression(pattern:#""contextJSON"\s*:\s*""#)
        let bytes=Array(html.utf8)
        for m in marker.matches(in:html,range:NSRange(html.startIndex...,in:html)).prefix(12) {
            guard let r=Range(m.range,in:html) else{continue}
            let start=html.utf8.distance(from:html.startIndex,to:r.upperBound)-1
            var i=start+1
            while i<bytes.count && bytes[i] != 34 {i += bytes[i]==92 ? 2:1}
            guard i<bytes.count,
                  let json=try? JSONDecoder().decode(String.self,from:Data(bytes[start...i])),
                  let root=try? JSONSerialization.jsonObject(with:Data(json.utf8)) as? Object,
                  let context=root["context"] as? Object,context["shortcode"] as? String==id,
                  let media=(root["gql_data"] as? Object)?["shortcode_media"] as? Object,
                  media["shortcode"] as? String==id else{continue}
            guard context["copyright_blocked"] as? Bool != true,media["has_drm"] as? Bool != true,
                  media["is_private"] as? Bool != true,media["downloadable"] as? Bool != false,
                  (media["owner"] as? Object)?["is_private"] as? Bool != true else{
                throw Problem("Instagram bu videoya erişim izni vermedi.",reason:"restricted")
            }
            if let raw=media["video_url"] as? String,let u=ThreadsPost.mediaURL(raw),u.port==nil {
                return [MediaChoice(url:u,label:"Reel · MP4",height:0)]
            }
        }
        return []
    }

    static func choices(_ html:String,url:URL,site:SocialLink) throws ->[MediaChoice] {
        guard SocialLink.site(url)==site,let id=identifier(url,site),!id.isEmpty else{return []}
        let denied=Problem("Bu gönderi için doğrudan indirme izni yok veya video korumalı.",reason:"restricted")
        var choices=[MediaChoice]()
        func add(_ raw:Any?,height:Int=0,label:String="MP4") {
            guard let text=raw as? String,let u=try? checked(text),site.acceptsMedia(u),
                  !choices.contains(where:{$0.url==u}),choices.count<24 else{return}
            let h=(1...16384).contains(height) ? height:0
            choices.append(MediaChoice(url:u,label:h>0 ? "\(h)p · MP4":label,height:h))
        }
        func parse(_ item:Object) throws {
            if item["has_drm"] as? Bool == true || item["is_private"] as? Bool == true ||
                item["isPrivate"] as? Bool == true || item["downloadable"] as? Bool == false {throw denied}
            switch site {
            case .youtube:
                guard (item["playabilityStatus"] as? Object)?["status"] as? String=="OK",
                      let streams=item["streamingData"] as? Object,streams["licenseInfos"]==nil,
                      (item["videoDetails"] as? Object)?["isPrivate"] as? Bool != true else{throw denied}
                for v in streams["formats"] as? [Object] ?? [] {
                    guard (v["mimeType"] as? String)?.hasPrefix("video/mp4")==true,
                          v["audioQuality"] != nil || v["audioChannels"] != nil,
                          v["drmFamilies"]==nil,v["signatureCipher"]==nil,v["cipher"]==nil else{continue}
                    add(v["url"],height:v["height"] as? Int ?? 0)
                }
                let adaptive=(streams["adaptiveFormats"] as? [Object] ?? []).filter {
                    $0["drmFamilies"]==nil && $0["signatureCipher"]==nil && $0["cipher"]==nil &&
                    $0["url"] is String && $0["targetDurationSec"]==nil
                }
                let audio=adaptive.filter {
                    let mime=$0["mimeType"] as? String ?? ""
                    let track=$0["audioTrack"] as? Object
                    return mime.hasPrefix("audio/mp4") && mime.contains("mp4a") &&
                        (track==nil || track?["audioIsDefault"] as? Bool==true)
                }.sorted{($0["bitrate"] as? Int ?? 0)>($1["bitrate"] as? Int ?? 0)}
                let sounds=audio.compactMap { item -> URL? in
                    guard let raw=item["url"] as? String,let u=try? checked(raw),site.acceptsMedia(u) else{return nil}
                    return u
                }
                if let sound=sounds.first {
                    for v in adaptive {
                        let mime=v["mimeType"] as? String ?? ""
                        guard mime.hasPrefix("video/mp4"),mime.contains("avc1") || mime.contains("hvc1"),
                              let h=v["height"] as? Int,h>0 else{continue}
                        let count=choices.count
                        add(v["url"],height:h)
                        if choices.count>count {choices[count].audioURL=sound}
                    }
                    let paired=choices.filter{$0.audioURL==sound}
                    for alternate in sounds.dropFirst().prefix(3) where alternate != sound {
                        for var candidate in paired {
                            candidate.audioURL=alternate
                            choices.append(candidate)
                        }
                    }
                }
            case .facebook:
                add(item["browser_native_hd_url"] ?? item["playable_url_quality_hd"],label:"HD · MP4")
                add(item["browser_native_sd_url"] ?? item["playable_url"],label:"SD · MP4")
            case .tiktok:
                if let video=item["video"] as? Object {
                    guard video["has_drm"] as? Bool != true,
                          item["secret"] as? Bool != true, item["privateItem"] as? Bool != true,
                          item["downloadEnabled"] as? Bool != false,video["downloadEnabled"] as? Bool != false else{throw denied}
                    add(video["downloadAddr"],label:"İndirmeye açık MP4")
                }
            case .x:
                let legacy=item["legacy"] as? Object ?? item
                let media=(legacy["extended_entities"] as? Object)?["media"] as? [Object] ?? []
                for (index,m) in media.enumerated() where m["type"] as? String == "video" {
                    guard (m["ext_media_availability"] as? Object)?["status"] as? String ?? "Available" == "Available",
                          (m["allow_download_status"] as? Object)?["allow_download"] as? Bool != false else {throw denied}
                    let variants=(m["video_info"] as? Object)?["variants"] as? [Object] ?? []
                    for v in variants.sorted(by:{($0["bitrate"] as? Int ?? 0)>($1["bitrate"] as? Int ?? 0)}) where v["content_type"] as? String == "video/mp4" {
                        let kbps=(v["bitrate"] as? Int ?? 0)/1000
                        add(v["url"],label:"Video \(index+1) · "+(kbps>0 ? "\(kbps) kb/s":"MP4"))
                    }
                }
            default:break
            }
        }
        func visit(_ value:Any,depth:Int) throws {
            guard depth<48 else{return}
            if let list=value as? [Any] {
                for child in list {try visit(child,depth:depth+1)}
            }else if let o=value as? Object {
                let match:Bool
                switch site {
                case .youtube:match=(o["videoDetails"] as? Object)?["videoId"] as? String==id
                case .x:match=(o["rest_id"] ?? o["id_str"]) as? String==id
                case .instagram:match=false
                default:match=(o["id"] ?? o["videoId"]) as? String==id
                }
                if match {try parse(o)}
                for child in o.values where child is Object || child is [Any] {try visit(child,depth:depth+1)}
            }
        }
        let scripts=try NSRegularExpression(pattern:#"(?is)<script\b[^>]*>(.*?)</script>"#)
        for m in scripts.matches(in:html,range:NSRange(html.startIndex...,in:html)){
            guard let range=Range(m.range(at:1),in:html), html[range].contains(id) else{continue}
            var raw=String(html[range]).trimmingCharacters(in:.whitespacesAndNewlines)
            if site == .youtube,raw.hasPrefix("var ytInitialPlayerResponse = ") {
                raw=String(raw.dropFirst("var ytInitialPlayerResponse = ".count))
                if raw.hasSuffix(";"){raw.removeLast()}
            }
            guard let data=try? JSONSerialization.jsonObject(with:Data(raw.utf8)) else{continue}
            try visit(data,depth:0)
        }
        return choices.sorted{$0.height>$1.height}
    }
}

// These three sites sometimes populate a public player after loading the page.
// Only accept an unprotected HTTPS MP4 bound to the requested permalink.
@MainActor private final class PublicPlayer:NSObject,WKNavigationDelegate {
    let site:SocialLink
    let id:String
    private var denied=false
    init(site:SocialLink,id:String) {self.site=site;self.id=id}
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                 decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        guard let url=action.request.url,url.scheme=="https",url.user==nil,url.password==nil,url.port==nil,
              SocialLink.site(url)==site,ProgressiveMedia.identifier(url,site)==id else{
            decisionHandler(.cancel);return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView:WKWebView,decidePolicyFor response:WKNavigationResponse,
                 decisionHandler:@escaping(WKNavigationResponsePolicy)->Void) {
        if response.isForMainFrame,let http=response.response as? HTTPURLResponse,!(200...299).contains(http.statusCode) {
            denied=true;decisionHandler(.cancel);return
        }
        decisionHandler(.allow)
    }
    func resolve(_ url:URL) async ->[MediaChoice] {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view=WKWebView(frame:CGRect(x:0,y:0,width:390,height:844),configuration:config)
        view.navigationDelegate=self
        defer {view.stopLoading();view.navigationDelegate=nil}
        view.load(URLRequest(url:url,timeoutInterval:12))
        let script = #"""
        const videos=Array.from(document.querySelectorAll('video'));
        const matched=[];
        function belongs(link) {
          const u=new URL(link.href,location.href);
          if(u.hostname!==location.hostname)return false;
          return u.pathname.split('/').includes(id)||u.searchParams.get("v")===id;
        }
        for(const video of videos){
          if(video.mediaKeys || video.controlsList?.contains("nodownload"))continue;
          const post=video.closest('article,[role="article"]');
          const links=Array.from(post?.querySelectorAll('a[href*="/status/"],a[href*="/videos/"],a[href*="/p/"],a[href*="/reel/"],a[href*="/watch?"]')||[]);
          if(links.length ? !links.every(belongs) :
             videos.length!==1 || !Array.from(document.querySelectorAll('link[rel="canonical"]')).some(belongs))continue;
          for(const src of [video.currentSrc,video.src,...Array.from(video.querySelectorAll("source[src]"),s=>s.src)]){
            if(src && !matched.includes(src))matched.push(src);
          }
        }
        return matched.slice(0,16)
        """#
        for _ in 0..<24 {
            try? await Task.sleep(nanoseconds:500_000_000)
            if Task.isCancelled || denied {return []}
            guard let current=view.url,SocialLink.site(current)==site, ProgressiveMedia.identifier(current,site)==id else{continue}
            let candidates:[String]=await withCheckedContinuation { done in
                view.callAsyncJavaScript(script,arguments:["id":id],in:nil,in:.defaultClient) { result in
                    if case .success(let data)=result {done.resume(returning:data as? [String] ?? [])}
                    else {done.resume(returning:[])}
                }
            }
            let valid=candidates.compactMap{try? checked($0)}.filter{site.acceptsMedia($0) && $0.pathExtension.lowercased()=="mp4"}
            if !valid.isEmpty {return valid.enumerated().map {MediaChoice(url:$0.element,label:"Video \($0.offset+1) · Oynatıcı",height:0)}}
        }
        return []
    }
}

#if KELEBEK_ENGINE
import VideoToolbox

private enum BundledYouTube {
    struct Track:Decodable {
        let url:URL
        let height:Int
        let rate:Double
        let preference:Int?
        let codec:String
    }
    static let queue=DispatchQueue(label:"tr.kelebek.youtube",qos:.userInitiated)
    static func extract(_ id:String) async ->[MediaChoice] {
        guard id.range(of:#"^[A-Za-z0-9_-]{11}$"#,options:.regularExpression) != nil,
              let executable=Bundle.main.executablePath else{return []}
        return await withCheckedContinuation { done in
            queue.async {
                let home=Bundle.main.bundleURL.appendingPathComponent("python").path
                guard let result=KelebekExtract(home,executable,id) else{done.resume(returning:[]);return}
                defer {free(result)}
                let data=Data(bytes:result,count:strlen(result))
                let tracks=((try? JSONDecoder().decode([Track].self,from:data)) ?? []).filter {
                    SocialLink.youtube.acceptsMedia($0.url) && $0.url.host?.hasSuffix(".googlevideo.com")==true
                }
                let audio=tracks.filter{$0.codec.hasPrefix("mp4a")}.sorted {
                    ($0.preference ?? 0,$0.rate) > ($1.preference ?? 0,$1.rate)
                }
                guard let sound=audio.first else{done.resume(returning:[]);return}
                let av1=VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
                let videos=tracks.filter {
                    (1...4320).contains($0.height) && ($0.codec.hasPrefix("avc1") || $0.codec.hasPrefix("hvc1") || (av1 && $0.codec.hasPrefix("av01")))
                }.sorted { ($0.height,$0.rate) > ($1.height,$1.rate) }
                var options=[MediaChoice]()
                for a in audio.prefix(2) where a.preference==sound.preference {
                    for v in videos.prefix(16) {
                        options.append(MediaChoice(url:v.url,label:"\(v.height)p · MP4",height:v.height,audioURL:a.url))
                    }
                }
                done.resume(returning:options)
            }
        }
    }
}
#endif

#if KELEBEK_ENGINE && DEBUG && targetEnvironment(simulator)
extension Resolver {
    static func testEmbeddedEngine(_ root:URL) {
        BundledYouTube.queue.async {
            guard let executable=Bundle.main.executablePath else{return}
            let home=Bundle.main.bundleURL.appendingPathComponent("python").path
            guard let value=KelebekExtract(home,executable,"") else{return}
            defer {free(value)}
            if String(cString:value)=="[]" {
                try? Data("OK".utf8).write(to:root.appendingPathComponent("engine-check"))
            }
        }
    }
}
#endif
