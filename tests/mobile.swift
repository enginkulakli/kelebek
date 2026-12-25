import Foundation

@main struct MobileProbes {
    static func main() async throws {
        func parse(_ input:String,_ script:String) throws -> [MediaChoice] {
            let url=try SocialLink.input(input)
            return try ProgressiveMedia.choices("<script>"+script+"</script>",url:url,site:SocialLink.site(url)!)
        }
        let reel=try SocialLink.input("https://www.instagram.com/reel/Test_1/?cnvx=example")
        precondition(Inbox.canonical(reel).absoluteString=="https://www.instagram.com/reel/Test_1/")
        let signed=try SocialLink.input("https://a.cdninstagram.com/v.mp4?token=test")
        precondition(Inbox.canonical(signed)==signed)
        let youtube="https://www.youtube.com/shorts/target"
        let mp4=try parse(youtube,#"var ytInitialPlayerResponse = {"videoDetails":{"videoId":"target"},"playabilityStatus":{"status":"OK"},"streamingData":{"formats":[{"mimeType":"video/mp4","height":720,"audioChannels":2,"url":"https://a.googlevideo.com/v"},{"mimeType":"video/mp4","height":1080,"url":"https://a.googlevideo.com/onlyVideo"},{"mimeType":"video/mp4","audioQuality":"A","url":"https://example.org/foo.mp4"},{"mimeType":"video/mp4","audioQuality":"A","signatureCipher":"protected"}]}};"#)
        precondition(mp4.map{$0.height}==[720])
        let fb=try parse("https://www.facebook.com/c/videos/123/",#"[{"id":"999","playable_url":"https://a.fbcdn.net/other.mp4"},{"id":"123","browser_native_sd_url":"https://a.fbcdn.net/s.mp4","browser_native_hd_url":"https://a.fbcdn.net/h.mp4"}]"#)
        precondition(fb.map{$0.url.path}==["/h.mp4","/s.mp4"])
        let x=try parse("https://x.com/u/status/331",#"{"rest_id":"331","legacy":{"extended_entities":{"media":[{"type":"video","video_info":{"variants":[{"content_type":"application/x-mpegURL","url":"https://video.twimg.com/v.m3u8"},{"content_type":"video/mp4","url":"https://video.twimg.com/x.mp4","bitrate":900000}]}}]}}}"#)
        precondition(x.count==1 && x[0].label.contains("900 kb/s"))
        let tik="https://www.tiktok.com/@abc/video/42"
        let tk=try parse(tik,#"{"itemStruct":{"id":"42","video":{"downloadAddr":"https://a.tiktokcdn.com/my-video","playAddr":"https://a.tiktokcdn.com/v.mp4"}}}"#)
        precondition(tk.count==1 && tk[0].url.path=="/my-video")
        for (u,s) in [(youtube,#"{"videoDetails":{"videoId":"target"},"playabilityStatus":{"status":"LOGIN_REQUIRED"}}"#),
                      (tik,#"{"id":"42","downloadEnabled":false,"video":{"downloadAddr":"https://a.tiktokcdn.com/a.mp4"}}"#)] {
            do { _=try parse(u,s);preconditionFailure("restricted source") }
            catch let e as Problem {precondition(e.reason=="restricted")}
        }
        let paired=try parse(youtube,#"{"videoDetails":{"videoId":"target"},"playabilityStatus":{"status":"OK"},"streamingData":{"adaptiveFormats":[{"mimeType":"video/mp4; codecs=avc1","height":1080,"url":"https://a.googlevideo.com/hd"},{"mimeType":"video/mp4; codecs=avc1","height":720,"signatureCipher":"protected","url":"https://a.googlevideo.com/blocked"},{"mimeType":"audio/mp4; codecs=mp4a","url":"https://a.googlevideo.com/audio"}]}}"#)
        precondition(paired.count==1 && paired[0].height==1080 && paired[0].audioURL?.path=="/audio")
        let fallback=try parse(youtube,#"{"videoDetails":{"videoId":"target"},"playabilityStatus":{"status":"OK"},"streamingData":{"formats":[{"mimeType":"video/mp4","height":1080,"audioChannels":2,"url":"https://a.googlevideo.com/stale"}],"adaptiveFormats":[{"mimeType":"video/mp4; codecs=avc1","height":1080,"url":"https://a.googlevideo.com/hd"},{"mimeType":"audio/mp4; codecs=mp4a","bitrate":256000,"url":"https://a.googlevideo.com/rejected"},{"mimeType":"audio/mp4; codecs=mp4a","bitrate":128000,"url":"https://a.googlevideo.com/good"}]}}"#)
        var probes=[String]()
        let usable=try await Resolver.verifiedYouTube(fallback) { url in
            probes.append(url.path)
            return ["/stale","/rejected"].contains(url.path) ? 403:206
        }
        precondition(usable.count==1 && usable[0].height==1080 && usable[0].audioURL?.path=="/good")
        precondition(probes.filter{$0=="/hd"}.count==1)
        do {
            _=try await Resolver.verifiedYouTube(fallback){_ in 403}
            preconditionFailure("denied streams")
        } catch let e as Problem {precondition(e.reason=="forbidden")}
        let noAudio=try parse(youtube,#"{"videoDetails":{"videoId":"target"},"playabilityStatus":{"status":"OK"},"streamingData":{"adaptiveFormats":[{"mimeType":"video/mp4; codecs=avc1","height":1080,"url":"https://a.googlevideo.com/hd"}]}}"#)
        precondition(noAudio.isEmpty)
        let embed=#"<script>s.handle({"contextJSON":"{\"context\":{\"shortcode\":\"Test_1\",\"copyright_blocked\":false},\"gql_data\":{\"shortcode_media\":{\"shortcode\":\"Test_1\",\"video_url\":\"https://a.cdninstagram.com/v.mp4?token=test\"}}}"})</script>"#
        let matched=try ProgressiveMedia.instagramEmbed(embed,id:"Test_1")
        let other=try ProgressiveMedia.instagramEmbed(embed,id:"Other")
        precondition(matched.first?.url==signed && other.isEmpty)
        do {
            _=try ProgressiveMedia.instagramEmbed(embed.replacingOccurrences(of:"false",with:"true"),id:"Test_1")
            preconditionFailure("blocked embed")
        } catch let e as Problem {precondition(e.reason=="restricted")}
        print("IOS_PROGRESSIVE_ID_AUDIO_AND_AUTHORIZATION_OK")
    }
}
