import Foundation

private final class Redirects:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        guard let url=request.url, url.scheme=="https",url.user==nil,url.password==nil,url.port==nil,
              let site=task.originalRequest?.url.flatMap(SocialLink.site),
              SocialLink.site(url)==site || site.acceptsMedia(url) || task.originalRequest?.url?.host=="t.co" && SocialLink.site(url) != nil
        else {completionHandler(nil);return}
        completionHandler(request)
    }
}

enum Resolver {
    static func resolve(_ raw:String) async throws -> [MediaChoice] {
        let url=SocialLink.normalized(try SocialLink.input(raw))
        guard url.scheme=="https" else {throw Problem("HTTPS bağlantısı gerekli.")}
        let ext=url.pathExtension.lowercased()
        if ["mp4","mov","m4v"].contains(ext) {return [MediaChoice(url:url,label:"Özgün kalite",height:0)]}
        if ["m3u8","mpd","webm"].contains(ext) {
            throw Problem("Bu akışın Dosyalar’a aktarımı için Mac sürümünü kullanın.")
        }
        guard let site=SocialLink.site(url) else {
            // Extensionless progressive media may have a signed query.
            var request=URLRequest(url:url,timeoutInterval:12)
            request.httpMethod="HEAD"
            let session=URLSession(configuration:.ephemeral)
            defer {session.finishTasksAndInvalidate()}
            let (_,response)=try await session.data(for:request)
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
        func page(_ url:URL,embed:Bool) async throws -> [MediaChoice] {
            let (stream,response)=try await session.bytes(from:url)
            guard let http=response as? HTTPURLResponse,let final=http.url, (200...299).contains(http.statusCode) else{
                throw Problem("\(site.rawValue) gönderiye erişim vermedi. Herkese açık bağlantıyı kontrol edin.")
            }
            if ["video/mp4","video/quicktime"].contains(response.mimeType ?? ""),site.acceptsMedia(final) {
                return [MediaChoice(url:final,label:"Özgün kalite",height:0)]
            }
            guard let host=SocialLink.site(final),http.expectedContentLength<=16_777_216 else{throw Problem("Gönderi doğrulanamadı.")}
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
                let parts=final.pathComponents
                if let i=parts.firstIndex(where:{["reel","reels","p","tv"].contains($0)}),i+1<parts.count {
                    let urls=try ThreadsPost.videos(html,parts[i+1])
                    if !urls.isEmpty {return urls.enumerated().map{MediaChoice(url:$0.element,label:"Video \($0.offset+1) · MP4",height:0)}}
                }
            }
            return try MediaChoice.previews(html,site:host)
        }
        var choices=try await page(url,embed:false)
        if choices.isEmpty,site == .threads,let code=ThreadsPost.code(url) {
            let pageView=await RenderedPost(code:code)
            let rendered=await pageView.load(url)
            withExtendedLifetime(pageView){}
            choices=rendered.enumerated().map{MediaChoice(url:$0.element,label:"Video \($0.offset+1) · Oynatıcı",height:0)}
            if choices.isEmpty {choices=try await page(url.appendingPathComponent("embed"),embed:true)}
        }
        guard !choices.isEmpty else{
            throw Problem("\(site.rawValue) doğrudan indirilebilir video sunmadı. Oturum, DRM veya ayrı ses ve görüntü gerektiren içerikler iPhone’da desteklenmiyor.")
        }
        return choices
    }
}
