import SwiftUI
import AppKit
import UserNotifications

class Store: ObservableObject {
    @Published var jobs=[Job]()
    @Published var warning=""
    var active=Set<UUID>()
    var timer:Timer?
    let state=support.appendingPathComponent("indirilenler.json")
    init(){
        do {
            try mkdir(inbox)
            if fm.fileExists(atPath:state.path){jobs=try JSONDecoder().decode([Job].self,from:Data(contentsOf:state))}
            for i in jobs.indices where jobs[i].status=="Devam Edenler" {jobs[i].status="Hata";jobs[i].detail="Önceki oturum kapandı. Yeniden deneyebilirsiniz."}
            try register()
        } catch {warning="Ayarlar veya tarayıcı bağlantısı yüklenemedi."}
        timer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in self?.tick()}
    }
    func save() throws {try JSONEncoder().encode(jobs).write(to:state,options:.atomic)}
    func persist(){do {try save()}catch{warning="İndirme geçmişi kaydedilemedi."}}
    func add(_ job:Job){jobs.insert(job,at:0);persist();tick()}
    func retry(_ id:UUID){if let i=jobs.firstIndex(where:{$0.id==id}){jobs[i].status="İndirme Kuyruğu";jobs[i].detail="";jobs[i].fraction=0;persist();tick()}}
    func tick(){
        for file in (try? fm.contentsOfDirectory(at:inbox,includingPropertiesForKeys:nil)) ?? [] where file.pathExtension=="json" {
            do{
                let job=try JSONDecoder().decode(Job.self,from:Data(contentsOf:file))
                if !jobs.contains(where:{$0.id==job.id}){jobs.insert(job,at:0)}
                try save();try fm.removeItem(at:file)
            }catch{warning="Tarayıcıdan gelen kayıt okunamadı veya kaydedilemedi."}
        }
        let limit=max(1,min(4,UserDefaults.standard.integer(forKey:"limit")))
        while active.count<limit,let i=jobs.lastIndex(where:{$0.status=="İndirme Kuyruğu"}){
            let job=jobs[i]; active.insert(job.id);jobs[i].status="Devam Edenler";persist()
            let folder=URL(fileURLWithPath:UserDefaults.standard.string(forKey:"folder") ?? fm.urls(for:.downloadsDirectory,in:.userDomainMask)[0].path)
            DispatchQueue.global(qos:.utility).async{
                var errorText:String?
                do {try download(job,folder:folder){value,detail in DispatchQueue.main.async{
                    if let i=self.jobs.firstIndex(where:{$0.id==job.id}){self.jobs[i].fraction=value;self.jobs[i].detail=detail}
                }}} catch {errorText=(error as? Problem)?.message ?? "Dosya kaydedilemedi. Klasör erişimini kontrol edin."}
                let result=errorText
                DispatchQueue.main.async{
                    self.active.remove(job.id)
                    if let i=self.jobs.firstIndex(where:{$0.id==job.id}){
                        self.jobs[i].status=result==nil ? "Tamamlananlar":"Hata"
                        self.jobs[i].detail=result ?? "Tamamlandı"
                    }
                    self.persist()
                    if result==nil,UserDefaults.standard.bool(forKey:"notify"){
                        let c=UNMutableNotificationContent();c.title="İndirme tamamlandı";c.body=job.title
                        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:job.id.uuidString,content:c,trigger:nil))
                    }
                }
            }
        }
    }
}
let sections=["İndirilenler","Devam Edenler","İndirme Kuyruğu","Tamamlananlar","Bağlantıdan İndir","Ayarlar"]
typealias LocalState<Value> = SwiftUI.State<Value>
struct Panel:View {
    @ObservedObject var store:Store
    @LocalState private var section="Bağlantıdan İndir"
    @LocalState private var url=""
    @LocalState private var name=""
    @LocalState private var selected=""
    @LocalState private var message=""
    @LocalState private var info:Info?
    @LocalState private var busy=false
    @AppStorage("folder") var folder=fm.urls(for:.downloadsDirectory,in:.userDomainMask)[0].path
    @AppStorage("limit") var limit=1
    @AppStorage("background") var background=true
    @AppStorage("notify") var notify=false
    @AppStorage("theme") var theme="Sistem"
    var body:some View {
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:10){
                HStack{Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:42,height:42);Text("Kelebek").font(.title2.bold())}.padding(.bottom,18)
                ForEach(sections,id:\.self){s in Button{section=s}label:{Text(s).frame(maxWidth:.infinity,alignment:.leading).padding(8).background(section==s ? Color.accentColor.opacity(0.16):Color.clear).cornerRadius(7)}.buttonStyle(.plain)}
                Spacer()
            }.padding(18).frame(width:195).background(.regularMaterial)
            Divider()
            VStack(alignment:.leading,spacing:16){
                Text(section).font(.largeTitle.bold())
                if !store.warning.isEmpty{Text(store.warning).foregroundStyle(.orange)}
                if section=="Bağlantıdan İndir"{
                    TextField("Video bağlantısını yapıştırın",text:$url).textFieldStyle(.roundedBorder).onChange(of:url){_ in info=nil;message=""}
                    Button(busy ? "Kaliteler aranıyor…":"Kaliteleri getir"){inspect()}.disabled(busy || url.isEmpty)
                    if let result=info {
                        TextField("Dosya adı",text:$name).textFieldStyle(.roundedBorder)
                        Picker("Kalite ve format",selection:$selected){ForEach(result.formats,id:\.id){Text($0.label).tag($0.id)}}
                        Button("İndirmeyi başlat"){
                            store.add(Job(url:url,format:selected,quality:result.formats.first{$0.id==selected}?.label ?? selected,title:name,thumbnail:result.thumbnail))
                            section="İndirilenler";url="";info=nil
                        }.buttonStyle(.borderedProminent)
                    }
                    Text(message).foregroundStyle(.secondary)
                }else if section=="Ayarlar"{
                    Picker("Görünüm",selection:$theme){ForEach(["Sistem","Açık","Koyu"],id:\.self){Text($0)}}
                    Stepper("Eş zamanlı indirme: "+String(limit),value:$limit,in:1...4)
                    Toggle("Pencere kapanınca arka planda çalış",isOn:$background)
                    Toggle("Tamamlanınca bildirim göster",isOn:$notify).onChange(of:notify){v in if v{UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]){ok,_ in if !ok{DispatchQueue.main.async{notify=false;message="Bildirim izni verilmedi."}}}}}
                    Text(folder).font(.callout)
                    Button("İndirme klasörünü seç"){let p=NSOpenPanel();p.canChooseDirectories=true;p.canChooseFiles=false;if p.runModal() == .OK,let u=p.url{folder=u.path}}
                    Button("Chrome eklenti klasörünü göster"){NSWorkspace.shared.selectFile(nil,inFileViewerRootedAtPath:resources.appendingPathComponent("extension").path)}
                    Text(message)
                }else {
                    let rows=store.jobs.filter{section=="İndirilenler" || $0.status==section}
                    if rows.isEmpty{Text("Burada henüz indirme yok.").foregroundStyle(.secondary)}
                    ScrollView{VStack(spacing:12){ForEach(rows){j in
                        HStack{
                            if let s=j.thumbnail,let u=URL(string:s),u.scheme=="https"{AsyncImage(url:u){img in img.resizable().scaledToFit()}placeholder:{Color.clear}.frame(width:75,height:48)}
                            VStack(alignment:.leading,spacing:5){Text(j.title).bold();Text(j.quality+" · "+j.status).font(.caption)
                                ProgressView(value:j.fraction);Text(j.detail).font(.caption)
                                if j.status=="Hata"{Button("Yeniden dene"){store.retry(j.id)}}
                            }
                        }.padding(12).background(.regularMaterial).cornerRadius(10)
                    }}}
                }
                Spacer()
            }.padding(28).frame(maxWidth:.infinity,alignment:.leading)
        }.frame(minWidth:700,minHeight:440).accentColor(Color(red:0.12,green:0.55,blue:0.46)).preferredColorScheme(theme=="Sistem" ? nil : theme=="Koyu" ? .dark:.light)
    }
    func inspect(){
        let input=url.trimmingCharacters(in:.whitespacesAndNewlines);url=input;busy=true;message="";info=nil
        DispatchQueue.global().async{
            let result=Result{try probe(checked(input))}
            DispatchQueue.main.async{busy=false;guard url==input else{return}
                switch result{case .success(let r):info=r;name=r.title;selected=r.formats.first?.id ?? ""
                case .failure(let e):message=(e as? Problem)?.message ?? "Video bilgileri okunamadı."}
            }
        }
    }
}
final class Delegate:NSObject,NSApplicationDelegate {
    var window:NSWindow!,item:NSStatusItem!,store:Store!
    func applicationDidFinishLaunching(_ n:Notification){
        UserDefaults.standard.register(defaults:["background":true,"limit":1])
        store=Store()
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:800,height:500),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        window.title="Kelebek";window.isReleasedWhenClosed=false;window.contentView=NSHostingView(rootView:Panel(store:store));window.center()
        let menu=NSMenu()
        let show=menu.addItem(withTitle:"Kelebek’i aç",action:#selector(reveal),keyEquivalent:"");show.target=self
        menu.addItem(.separator());menu.addItem(withTitle:"Kelebek’ten çık",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength); item.button?.title="🦋";item.menu=menu
        let main=NSMenu(),appItem=NSMenuItem();main.addItem(appItem);appItem.submenu=menu.copy() as? NSMenu
        let edit=NSMenu(),editItem=NSMenuItem(title:"Düzen",action:nil,keyEquivalent:"");main.addItem(editItem);editItem.submenu=edit
        for (s,a,k) in [("Kes","cut:","x"),("Kopyala","copy:","c"),("Yapıştır","paste:","v"),("Tümünü seç","selectAll:","a")]{edit.addItem(withTitle:s,action:NSSelectorFromString(a),keyEquivalent:k)}
        NSApp.mainMenu=main;reveal()
    }
    @objc func reveal(){window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{reveal();return true}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{!UserDefaults.standard.bool(forKey:"background")}
}
