import AppKit
import SwiftUI

final class Observation:Store {
    var reveals=0
    var selected:URL?
    override func reveal(_ job:Job,select:([URL])->Void){
        reveals+=1
        super.reveal(job){urls in
            self.selected=urls.first
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }
}
@main struct FinderClick {
    static func settle(_ t:Double){
        let end=Date().addingTimeInterval(t)
        while Date()<end{
            if let event=NSApp.nextEvent(matching:.any,until:Date().addingTimeInterval(0.01),inMode:.default,dequeue:true){NSApp.sendEvent(event)}
            RunLoop.main.run(until:Date().addingTimeInterval(0.005))
        }
    }
    static func main()throws{
        let app=NSApplication.shared;app.setActivationPolicy(.regular)
        let tmp=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try mkdir(tmp);defer{try? fm.removeItem(at:tmp)}
        let store=Observation(root:tmp,integrate:false)
        let file=tmp.appendingPathComponent("Finder-testi.mp4")
        try Data([1,2,3]).write(to:file)
        var job=Job(url:"https://example.invalid/test.mp4",format:"best",quality:"Özgün",title:"Finder testi")
        job.output=try SavedFile(file);job.status="Tamamlananlar";job.fraction=1;store.jobs=[job]
        let w=NSWindow(contentRect:NSRect(x:120,y:120,width:820,height:520),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        let host=NSHostingView(rootView:DownloadRow(j:job,store:store,onDelete:{}).frame(width:520))
        w.contentView=host;w.setContentSize(host.fittingSize)
        app.finishLaunching();w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true);settle(1)
        // Exercise the actual row at its title, above the explicit action buttons.
        let point=host.convert(NSPoint(x:30,y:host.isFlipped ? 19 : host.bounds.height-19),to:nil)
        func click(_ count:Int){
            let now=ProcessInfo.processInfo.systemUptime
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{
                let e=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:now+(type == .leftMouseUp ? 0.02:0),windowNumber:w.windowNumber,context:nil,eventNumber:count,clickCount:count,pressure:type == .leftMouseDown ? 1:0)!
                app.postEvent(e,atStart:false)
            }
            settle(0.07)
        }
        click(1);settle(NSEvent.doubleClickInterval+0.1);precondition(store.reveals==0)
        click(1);click(2);settle(0.5)
        guard store.reveals==1,store.selected==file else{throw Problem("Çift tıklama Finder seçimini başlatmadı.")}
        print("SwiftUI satırında tek tık dosyayı açmadı; AppKit çift tık olayı Finder'a doğrulanan yolu gönderdi.")
    }
}
