import Foundation
import WebKit

// A fresh, nonpersistent page. Do not import Safari sessions or inspect the surrounding feed.
@MainActor final class RenderedPost:NSObject,WKNavigationDelegate {
    private var denied=false
    private let code:String
    init(code:String) {self.code=code}

    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                 decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        guard let url=action.request.url, url.scheme=="https",url.port==nil,
              url.user==nil,url.password==nil,SocialLink.site(url) == .threads,
              ThreadsPost.code(url)==code else {decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    func webView(_ webView:WKWebView,decidePolicyFor response:WKNavigationResponse,
                 decisionHandler:@escaping(WKNavigationResponsePolicy)->Void) {
        if response.isForMainFrame, let http=response.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            denied=true;decisionHandler(.cancel);return
        }
        decisionHandler(.allow)
    }
    func load(_ url:URL) async ->[URL] {
        guard let safe=URL(string:SocialLink.normalized(url).absoluteString),safe.scheme=="https",
              ThreadsPost.code(safe)==code else{return []}
        defer {withExtendedLifetime(self){}}
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view=WKWebView(frame:CGRect(x:0,y:0,width:390,height:844),configuration:config)
        view.navigationDelegate=self
        defer {view.stopLoading();view.navigationDelegate=nil}
        view.load(URLRequest(url:safe,timeoutInterval:12))
        for _ in 0..<40 {
            if Task.isCancelled || denied{return []}
            try? await Task.sleep(nanoseconds:500_000_000)
            guard let final=view.url,ThreadsPost.code(final)==code else{continue}
            let script = #"""
            const found=[];
            for (const v of document.querySelectorAll('video')) {
              if(v.mediaKeys || v.controlsList?.contains('nodownload')) continue;
              // Threads also renders plain nested divs. Stop at the nearest post,
              // never search the full feed or accept a reply for the parent.
              let matched=false;
              for(let el=v.parentElement;el && el!==document.body;el=el.parentElement){
                const ids=Array.from(el.querySelectorAll('a[href*="/post/"],a[href*="/t/"]'),a=>{
                  const u=new URL(a.href);
                  if(!/(^|\.)threads\.(com|net)$/i.test(u.hostname))return null;
                  return u.pathname.match(/\/(?:post|t)\/([\w-]+)/)?.[1];
                }).filter(Boolean);
                if(ids.length){matched=ids.every(id=>id===code);break;}
              }
              if(!matched)continue;
              for(const src of [v.currentSrc,v.src,...Array.from(v.querySelectorAll('source[src]'),s=>s.src)]) {
                if(src && !found.includes(src))found.push(src);
              }
            }
            return found.slice(0,32)
            """#
            let sources:[String]=await withCheckedContinuation { done in
                view.callAsyncJavaScript(script,arguments:["code":code],in:nil,in:.defaultClient) { result in
                    if case .success(let data)=result {done.resume(returning:data as? [String] ?? [])}
                    else {done.resume(returning:[])}
                }
            }
            let urls=sources.compactMap(ThreadsPost.mediaURL)
            if !urls.isEmpty{return urls}
        }
        return []
    }
}

#if os(macOS)
final class PostResult:@unchecked Sendable {
    private let ready=DispatchSemaphore(value:0)
    private var result=[URL]()
    func rendered(_ url:URL,_ code:String)->[URL] {
        // GUI download workers are off-main. A native messaging CLI must never block the main run loop.
        guard !Thread.isMainThread,Bundle.main.bundleURL.pathExtension=="app" else{return []}
        let work=Task { @MainActor in
            let page=RenderedPost(code:code)
            result=await page.load(url)
            withExtendedLifetime(page){}
            ready.signal()
        }
        guard ready.wait(timeout:.now()+24) == .success else{work.cancel();return []}
        return result
    }
}
#endif
