// macOS AVFoundation smoke test with two public HLS test streams.
// Build in a signed application bundle so background URL sessions have an app identity.
import AppKit
import AVFoundation

final class Probe:NSObject,AVAssetDownloadDelegate,@unchecked Sendable {
    var locations=[Int:URL]()
    var pending=Set<String>()
    let window=NSWindow(contentRect:NSRect(x:0,y:0,width:540,height:180),styleMask:[.titled,.closable],backing:.buffered,defer:false)
    let label=NSTextField(wrappingLabelWithString:"")
    lazy var session:AVAssetDownloadURLSession = {
        let conf=URLSessionConfiguration.background(withIdentifier:"tr.kelebek.test."+UUID().uuidString)
        conf.isDiscretionary=false
        conf.httpCookieStorage=nil
        conf.urlCredentialStorage=nil
        return AVAssetDownloadURLSession(configuration:conf,assetDownloadDelegate:self,delegateQueue:.main)
    }()
    func start(){
        window.title="Kelebek 31 · AVFoundation testi"
        label.frame=NSRect(x:14,y:8,width:505,height:160)
        window.contentView?.addSubview(label);window.center();window.makeKeyAndOrderFront(nil)
        let samples=["Apple":"https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_4x3/bipbop_4x3_variant.m3u8",
                     "Mux":"https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8"]
        for (name,url) in samples {
            pending.insert(name)
            let asset=AVURLAsset(url:URL(string:url)!)
            let config=AVAssetDownloadConfiguration(asset:asset,title:name)
            if name=="Mux" {
                let predicate=AVAssetVariantQualifier.predicate(forPresentationHeight:184,operatorType:.equalTo)
                config.primaryContentConfiguration.variantQualifiers=[AVAssetVariantQualifier(predicate:predicate)]
            }
            let task=session.makeAssetDownloadTask(downloadConfiguration:config)
            task.taskDescription=name;task.resume()
        }
        label.stringValue="Apple ve Mux test yayınları indiriliyor…"
        DispatchQueue.main.asyncAfter(deadline:.now()+180){
            guard !self.pending.isEmpty else{return}
            self.label.stringValue+="\nZaman aşımı"
            self.session.invalidateAndCancel()
        }
    }
    func urlSession(_ session:URLSession,assetDownloadTask task:AVAssetDownloadTask,willDownloadTo location:URL){locations[task.taskIdentifier]=location}
    func urlSession(_ session:URLSession,assetDownloadTask task:AVAssetDownloadTask,didFinishDownloadingTo location:URL){locations[task.taskIdentifier]=location}
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?){
        let name=task.taskDescription ?? "?"
        let location=locations.removeValue(forKey:task.taskIdentifier)
        defer {
            if let location {try? FileManager.default.removeItem(at:location)}
            pending.remove(name)
            if pending.isEmpty {label.stringValue+="\nTest bitti";session.finishTasksAndInvalidate()}
        }
        if let e=error as NSError? {label.stringValue+="\n\(name) · \(e.domain) \(e.code) · \(e.localizedDescription)";return}
        guard let location,AVURLAsset(url:location).assetCache?.isPlayableOffline==true else{label.stringValue+="\n\(name) eksik";return}
        label.stringValue+="\n\(name) · OFFLINE_OK · \(location.pathExtension) · \(task.countOfBytesReceived)"
    }
}
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let probe=Probe()
probe.start()
app.run()
