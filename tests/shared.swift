import Foundation

@main struct CoreTests {
    static func main() throws {
        var meter=RateMeter()
        _=meter.update(500_000,total:4_000_000,now:0)
        let first=meter.update(1_500_000,total:4_000_000,now:1)
        precondition(first.speed==1_000_000 && first.remaining==3 && first.fraction==0.375)
        precondition(first.detail.contains("1.00 MB/s") && first.detail.contains("4.00 MB"))
        let stalled=meter.update(1_500_000,total:nil,now:3)
        precondition(stalled.speed==0 && stalled.remaining==nil && stalled.fraction==nil)
        precondition(Recovery.complete(status:206,headers:["content-range":"bytes 5-9/10","content-length":"5"],size:10,start:5))
        precondition(!Recovery.complete(status:206,headers:["content-range":"bytes 5-9/20"],size:10,start:5))
        precondition(!Recovery.complete(status:200,headers:["content-length":"12"],size:10,start:0))
        precondition(!Recovery.complete(status:200,headers:[:],size:10,start:5))
        for (url,site) in [("www.threads.net/t/abc/", SocialLink.threads), ("threads.com/@foo/video/a",.threads),
              ("www.instagram.com/reel/id/",.instagram), ("fb.watch/a/",.facebook), ("youtu.be/a",.youtube),
              ("www.youtube.com/shorts/id",.youtube), ("vm.tiktok.com/id",.tiktok), ("t.co/id",.x), ("twitter.com/a/status/1",.x)] {
            let u=try SocialLink.input("Videoyu izle https://"+url+" şimdi")
            precondition(SocialLink.site(u)==site)
        }
        let bad=try checked("https://fake-threads.net/post/a")
        precondition(SocialLink.site(bad)==nil)
        let html=#"<script>{"shortcode":"id","video_url":"https:\/\/media.fbcdn.net\/v.mp4?key=1\u0026abc=2"}</script>"#
        let urls=try ThreadsPost.videos(html,"id")
        precondition(urls.first?.query=="key=1&abc=2")
        let meta = #"<meta property='og:video' content='https://evil.org/no.mp4'><meta content="https://v.cdninstagram.com/a.mp4" property="og:video:secure_url"><meta property="og:video:height" content="720">"#
        let choices=try MediaChoice.previews(meta,site:.instagram)
        precondition(choices.count==1 && choices.first?.height==720)
        do {
            _=try ThreadsPost.videos(#"<script>{"code":"id","has_drm":true}</script>"#+meta,"id")
            preconditionFailure("DRM metadata accepted")
        }catch let p as Problem {precondition(p.reason=="drm")}
        print("RATE_ETA_RANGE_LINKS_THREADS_DRM_OK")
    }
}
