import UniformTypeIdentifiers
import SafariServices
import CryptoKit
import SwiftUI
import AppKit
import AVKit
import UserNotifications
import Darwin

class Store: ObservableObject {
    @Published var jobs=[Job]()
    @Published var warning=""
    @Published var historyIssue:String?
    @Published var browserIssues=[String]()
    @Published var safariState="Eşleştirme bekleniyor."
    private var historyWritable=true
    private var nextSafariRetry=Date.distantPast
    var active=[UUID:TransferControl]()
    private var lastProgressWrite=Date.distantPast
    var quitting=false
    private var pendingDelete=[UUID:Bool]()
    var safari:SafariBridge?
    func enableSafari(copy:Bool) {
        let prefs=UserDefaults.standard
        let secret=prefs.string(forKey:"safariKey") ?? SymmetricKey(size:.bits256).withUnsafeBytes{Data($0).base64EncodedString()}
        do{
            if safari==nil {
                safari=try SafariBridge(secret:secret)
                safari?.start(ready:{[weak self] in self?.safariState="Safari yerel servisi hazır."},failed:{[weak self] error in
                    logFailure("Safari yerel servis",error);self?.safari=nil
                    self?.nextSafariRetry=Date().addingTimeInterval(10)
                    self?.safariState="Safari yerel servisi hazır değil. Yeniden bağlanılıyor."
                })
            }
            prefs.set(secret,forKey:"safariKey")
            if copy{NSPasteboard.general.clearContents();NSPasteboard.general.setString(secret,forType:.string)}
        }catch{logFailure("Safari yerel servis",error);safariState="Safari yerel servisi başlatılamadı.";nextSafariRetry=Date().addingTimeInterval(10)}
    }
    @Published var receiving=[Job]()
    private var cancelling=Set<UUID>()
    private var meters=[UUID:RateMeter]()
    func command(_ id:UUID,_ action:String,_ progress:Double?=nil)->[String:Any] {
        if action=="receiving", !receiving.contains(where:{$0.id==id}), !jobs.contains(where:{$0.id==id}) {
            meters[id]=RateMeter()
            _=meters[id]?.update(0,total:nil)
            receiving.append(Job(id:id,url:"",format:"incoming",quality:"Safari",title:"Safari videosu",status:"Aktarılıyor",detail:"Sekmeyi açık tutun."))
        }
        if let i=receiving.firstIndex(where:{$0.id==id}){
            switch action {
            case "pause":receiving[i].status="Duraklatıldı";receiving[i].detail="Sekmeyi açık tutun."
            case "resume":receiving[i].status="Aktarılıyor";meters[id]=RateMeter()
            case "cancel","interrupted":
                if action=="cancel" {
                    do {
                        let reply=try BrowserTransfers.shared.handle("browser-hls-abort",id,[:])
                        if reply["committed"] as? Bool == true {return ["status":"Hazırlanıyor"]}
                    }catch{return ["error":"Aktarım iptal edilemedi."]}
                }
                meters[id]=nil
                var j=receiving.remove(at:i)
                j.status=action=="cancel" ? "İptal edildi":"Kesildi"
                j.detail=action=="cancel" ? "Safari aktarımı iptal edildi.":"Sekme veya bağlantı kapandı. Bu akış devam edemez. Videoyu Safari’den yeniden gönderin."
                jobs.insert(j,at:0);persist()
            case "status":
                if let f=progress,f.isFinite {
                    if let (bytes,total)=BrowserTransfers.shared.heartbeat(id),receiving[i].status=="Aktarılıyor" {
                        let sample=meters[id,default:RateMeter()].update(bytes,total:total)
                        var text=sample.detail
                        if total==nil,f>0,f<1,sample.speed>0 {
                            let eta=ceil(Double(bytes)*(1/f-1)/sample.speed)
                            if eta>0,eta<31536000{text+=" · Yaklaşık "+String(Int(eta))+" sn"}
                        }
                        receiving[i].detail=text+" · Sekmeyi açık tutun."
                    }
                    receiving[i].fraction=min(0.99,max(0,f))
                }
            default:break
            }
        } else if let i=jobs.firstIndex(where:{$0.id==id}) {
            switch action {
            case "pause":
                if jobs[i].status=="İndirme Kuyruğu" {jobs[i].status="Duraklatıldı";persist()}
                else {pause(id)}
            case "resume":resume(id)
            case "cancel":
                if active[id] != nil {cancelling.insert(id);pause(id)}
                else if ["İndirme Kuyruğu","Duraklatıldı","Yarım Kaldı","Hata"].contains(jobs[i].status){finishCancel(i);persist();tick()}
            default:break
            }
        }
        guard let j=receiving.first(where:{$0.id==id}) ?? jobs.first(where:{$0.id==id}) else{return ["error":"Görev bulunamadı.","reason":"missing-job"]}
        return ["jobId":id.uuidString,"status":j.status,"progress":j.fraction,"detail":j.detail]
    }
    private func finishCancel(_ i:Int){
        guard jobs[i].output==nil else{return}
        jobs[i].status="İptal edildi";jobs[i].detail="İptal edildi"
        do {try eraseFiles(jobs[i]);try removeBrowserInputs(jobs[i])}
        catch {jobs[i].detail="İptal edildi. Geçici dosyalar silinemedi."}
    }
    var timer:Timer?
    let state:URL
    let incoming:URL
    init(root:URL=support, integrate:Bool=true){
        state=root.appendingPathComponent("indirilenler.json");incoming=root.appendingPathComponent("Gelen")
        do {
            try mkdir(root)
            if fm.fileExists(atPath:state.path){jobs=try JSONDecoder().decode([Job].self,from:Data(contentsOf:state))}
            for i in jobs.indices where ["Devam Edenler","Durduruluyor","Hazırlanıyor"].contains(jobs[i].status) {
                jobs[i].status="Yarım Kaldı";jobs[i].detail="Devam ettirebilir veya yeniden başlatabilirsiniz."
            }
        } catch {
            historyWritable=false;historyIssue="İndirme geçmişi okunamadı. Mevcut kayıt dosyası korundu."
            logFailure("Geçmiş açılışı",error)
        }
        guard integrate else{return}
        safariCommand={ [weak self] id,action,fraction in self?.command(id,action,fraction) ?? [:] }
        browserIssues=registerForCurrentApp()
        if UserDefaults.standard.string(forKey:"safariKey") != nil{enableSafari(copy:false)}
        timer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in self?.browserTick()}
    }
    func registerForCurrentApp()->[String]{
        let preferred=URL(fileURLWithPath:"/Applications/Kelebek.app",isDirectory:true)
        if let installed=Bundle(url:preferred), installed.bundleIdentifier==Bundle.main.bundleIdentifier,
           Bundle.main.bundleURL.resolvingSymlinksInPath() != preferred.resolvingSymlinksInPath(){
            return ["Birden fazla Kelebek kopyası var. Tarayıcı kaydı için /Applications/Kelebek.app uygulamasını açın."]
        }
        return register()
    }
    func save() throws {
        guard historyWritable else{throw Problem("İndirme geçmişi kullanılamıyor.")}
        try JSONEncoder().encode(jobs).write(to:state,options:.atomic)
    }
    func persist(){do {try save()}catch{warning="İndirme geçmişi kaydedilemedi."}}
    @discardableResult func add(_ job:Job)->Bool{
        if jobs.contains(where:{$0.id==job.id}) {return true}
        jobs.insert(job,at:0)
        do{try save();tick();return true}catch{jobs.removeFirst();warning="İndirme görevi kaydedilemedi.";logFailure("Kuyruk",error);return false}
    }
    func pause(_ id:UUID){
        guard let control=active[id],let i=jobs.firstIndex(where:{$0.id==id}) else{return}
        jobs[i].status="Durduruluyor";persist();control.stop()
    }
    func resume(_ id:UUID,fresh:Bool=false){
        guard active[id]==nil,let i=jobs.firstIndex(where:{$0.id==id}),["Yarım Kaldı","Duraklatıldı","Hata"].contains(jobs[i].status) else{return}
        if fresh && jobs[i].browserTracks==nil{do{try eraseFiles(jobs[i]);jobs[i].fraction=0}catch{warning="Kısmi dosya kaldırılamadı.";return}}
        jobs[i].status="İndirme Kuyruğu";jobs[i].detail="";persist();tick()
    }
    func erase(_ id:UUID,files:Bool){
        guard let i=jobs.firstIndex(where:{$0.id==id}) else{return}
        if active[id] != nil{pendingDelete[id]=files;pause(id);return}
        do{
            if files{try eraseFiles(jobs[i])}
            let removed=jobs[i]
            var remaining=jobs;remaining.remove(at:i)
            try JSONEncoder().encode(remaining).write(to:state,options:.atomic)
            jobs=remaining
            do {try removeBrowserInputs(removed)} catch {warning="Geçici Safari dosyaları temizlenemedi."}
        }catch{warning=(error as? Problem)?.message ?? "Silme tamamlanamadı. Kayıt korundu."}
    }
    func locateLegacy(_ id:UUID)->Bool{
        guard let i=jobs.firstIndex(where:{$0.id==id && $0.status=="Tamamlananlar"}) else{return false}
        let panel=NSOpenPanel();panel.title="Bu kayda ait tamamlanan dosyayı seçin";panel.prompt="Dosyayı ilişkilendir";panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        guard panel.runModal() == .OK,let url=panel.url else{return false}
        do{jobs[i].output=try SavedFile(url);persist();return true}
        catch{warning="Seçilen dosya doğrulanamadı.";return false}
    }
    func reveal(_ job:Job,select:([URL])->Void=NSWorkspace.shared.activateFileViewerSelecting){
        do{
            if let out=job.output {select([try out.verifiedURL()]);return}
            let folder=UserDefaults.standard.string(forKey:"folder").map{URL(fileURLWithPath:$0)} ?? fm.urls(for:.downloadsDirectory,in:.userDomainMask)[0]
            // An inferred legacy match may be shown, but deletion still requires explicit selection.
            let url:URL
            do{url=try legacyFile(job,defaultFolder:folder)}
            catch where job.folderPath==nil && folder != fm.urls(for:.downloadsDirectory,in:.userDomainMask)[0]{
                url=try legacyFile(job,defaultFolder:fm.urls(for:.downloadsDirectory,in:.userDomainMask)[0])
            }
            select([url])
        }catch{logFailure("Finder seçimi",error);warning=(error as? Problem)?.message ?? "Dosya taşınmış veya silinmiş."}
    }
    func browserTick(){
        guard !quitting else{return}
        let request=traceRoot.appendingPathComponent("report-request")
        if let raw=try? String(contentsOf:request,encoding:.utf8),let op=UUID(uuidString:raw){
            try? fm.removeItem(at:request)
            DispatchQueue.main.async{NSApp.activate(ignoringOtherApps:true);saveDiagnosticReport(op.uuidString)}
        }
        if safari==nil,Date()>=nextSafariRetry,UserDefaults.standard.string(forKey:"safariKey") != nil {enableSafari(copy:false)}
        tick()
    }
    func stopAll(){quitting=true;for id in Array(active.keys){pause(id)}}
    func tick(){
        guard !quitting,historyWritable else{return}
        for file in (try? fm.contentsOfDirectory(at:incoming,includingPropertiesForKeys:nil)) ?? [] where file.pathExtension=="json" {
            do{
                var job=try JSONDecoder().decode(Job.self,from:Data(contentsOf:file))
                if let deadline=job.requestDeadline,deadline<Date(){try fm.removeItem(at:file);continue}
                job.requestDeadline=nil
                if !jobs.contains(where:{$0.id==job.id}){
                    meters[job.id]=nil
                    receiving.removeAll{$0.id==job.id}
                    if job.hlsOrigin != nil {job.preferOffline=UserDefaults.standard.bool(forKey:"offlineHLS")}
                    jobs.insert(job,at:0)
                    do{try save()}catch{jobs.removeFirst();throw error}
                }
                try fm.removeItem(at:file)
            }catch{logFailure("Tarayıcı kuyruğu",error);warning="Tarayıcı görevi diske kaydedilemedi."}
        }
        let limit=max(1,min(4,UserDefaults.standard.integer(forKey:"limit")))
        while active.count<limit,let i=jobs.lastIndex(where:{$0.status=="İndirme Kuyruğu"}){
            let folder=URL(fileURLWithPath:jobs[i].folderPath ?? UserDefaults.standard.string(forKey:"folder") ?? fm.urls(for:.downloadsDirectory,in:.userDomainMask)[0].path)
            jobs[i].folderPath=folder.path
            let job=jobs[i],control=TransferControl()
            active[job.id]=control;jobs[i].status="Hazırlanıyor";persist()
            DispatchQueue.global(qos:.utility).async{
                var errorText:String?
                var saved:SavedFile?
                var paused=false
                do {saved=try download(job,folder:folder,control:control){value,detail in DispatchQueue.main.async{
                    if let i=self.jobs.firstIndex(where:{$0.id==job.id}){if self.jobs[i].status=="Hazırlanıyor"{self.jobs[i].status="Devam Edenler";playCompletionSound(UserDefaults.standard.string(forKey:"startSound") ?? "Kanat")};self.jobs[i].fraction=value;self.jobs[i].detail=detail
                        if self.lastProgressWrite.timeIntervalSinceNow < -2 {self.lastProgressWrite=Date();self.persist()}
                    }
                }}} catch is Paused {paused=true} catch {logFailure("İndirme",error);errorText=(error as? Problem)?.message ?? "Dosya kaydedilemedi. Klasör erişimini kontrol edin."}
                let result=errorText, output=saved, wasPaused=paused
                DispatchQueue.main.async{
                    self.active.removeValue(forKey:job.id)
                    if let i=self.jobs.firstIndex(where:{$0.id==job.id}){
                        self.jobs[i].output=output
                        self.jobs[i].status=wasPaused ? "Duraklatıldı" : result==nil ? "Tamamlananlar":(hasPartialTransfer(job,folder) ? "Yarım Kaldı":"Hata")
                        if output != nil {self.jobs[i].fraction=1;self.jobs[i].completedAt=Date()}
                        self.jobs[i].detail=result ?? (wasPaused ? "Kısmi dosya korundu." : "Tamamlandı")
                        if self.cancelling.remove(job.id) != nil && output==nil {self.finishCancel(i)}
                        if let tail=output?.quietTail {
                            let value=String(format:"%.2f",tail)
                            self.jobs[i].detail="Tamamlandı. Sondaki "+value+" sn sessiz bölüm korundu."
                        }
                    }

                    let deleting=self.pendingDelete.removeValue(forKey:job.id)
                    if let files=deleting {self.erase(job.id,files:files)}
                    do {
                        try self.save()
                        if output != nil && deleting==nil {
                            do {try removeBrowserInputs(job)} catch {self.warning="Geçici Safari dosyaları temizlenemedi."}
                        }
                    } catch {self.warning="İndirme geçmişi kaydedilemedi."}
                    if self.quitting && self.active.isEmpty {NSApp.reply(toApplicationShouldTerminate:true)}
                    if !self.quitting {self.tick()}
                    if output != nil && deleting==nil {
                        let choice=UserDefaults.standard.string(forKey:"sound") ?? "Sistem sesi"
                        if UserDefaults.standard.bool(forKey:"notify"){
                        let c=UNMutableNotificationContent();c.title="Kelebek 🦋";c.body="İndirme tamamlandı · "+job.title
                        c.sound=nil
                        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:job.id.uuidString,content:c,trigger:nil))
                        }
                        playCompletionSound(choice)
                    }
                }
            }
        }
    }
}
let sections=["İndirmeler","Tamamlananlar","Bağlantıdan İndir","Ayarlar"]
struct DownloadRow:View {
    let j:Job
    @ObservedObject var store:Store
    @LocalState private var playback:AVPlayer?
    let onDelete:()->Void
    var statusText:String {
        let labels=["Devam Edenler":"İndiriliyor","İndirme Kuyruğu":"Bekliyor","Tamamlananlar":"Tamamlandı"]
        let status=labels[j.status] ?? j.status
        if let actual=j.output?.dimensions,let height=j.expectedHeight,height>0,!actual.hasSuffix("×"+String(height)) {
            return "Kaynak "+String(height)+"p bildirdi · Dosya "+actual+" · "+status
        }
        return (j.output?.dimensions ?? j.quality)+" · "+status
    }
    var fileDescription:String? {
        guard let output=j.output else{return nil}
        var parts=[URL(fileURLWithPath:output.path).lastPathComponent]
        if let bytes=output.bytes {parts.append(ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file))}
        if let date=j.completedAt ?? output.created {parts.append(date.formatted())}
        return parts.joined(separator:" · ")
    }
    var body:some View {
        HStack{
                            if let s=j.thumbnail,let u=URL(string:s),u.scheme=="https"{AsyncImage(url:u){img in img.resizable().scaledToFit()}placeholder:{Color.clear}.frame(width:75,height:48)}
                            VStack(alignment:.leading,spacing:5){Text(j.title).bold().accessibilityIdentifier("kelebek-title-"+j.id.uuidString);Text(statusText).font(.caption)
                                if let description=fileDescription {Text(description).font(.caption)}
                                ProgressView(value:j.fraction);Text("%"+String(Int(max(0,min(1,j.fraction))*100))+" · "+j.detail).font(.caption)
                                HStack{
                                    if ["Devam Edenler","Hazırlanıyor","İndirme Kuyruğu","Aktarılıyor"].contains(j.status){Button("Duraklat"){_=store.command(j.id,"pause")}}
                                    if ["Devam Edenler","Hazırlanıyor","İndirme Kuyruğu","Aktarılıyor","Duraklatıldı","Yarım Kaldı","Hata"].contains(j.status){Button("İptal"){_=store.command(j.id,"cancel")}}
                                    if ["Yarım Kaldı","Duraklatıldı","Hata"].contains(j.status){Button("Devam Ettir"){_=store.command(j.id,"resume")}}
                                    if j.status=="Yarım Kaldı" && j.browserTracks==nil{Button("Yeniden Başlat"){store.resume(j.id,fresh:true)}}
                                    if j.status=="Tamamlananlar" {
                                        Button("Oynat"){
                                            do {
                                                guard let file=try j.output?.verifiedURL() else{store.reveal(j);return}
                                                if file.pathExtension=="movpkg" {playback=AVPlayer(url:file)}
                                                else if !NSWorkspace.shared.open(file){store.reveal(j)}
                                            }catch{store.warning="Dosya açılamadı."}
                                        }
                                        .sheet(isPresented:Binding(get:{playback != nil},set:{if !$0 {playback?.pause();playback=nil}})){
                                            VStack {
                                                VideoPlayer(player:playback).onAppear{playback?.play()}
                                                Button("Kapat"){playback?.pause();playback=nil}
                                            }.frame(minWidth:640,minHeight:400).padding()
                                        }
                                        Button("Finder’da Göster"){store.reveal(j)}
                                    }
                                    Button("Sil"){onDelete()}.disabled(j.status=="Durduruluyor" || store.receiving.contains{$0.id==j.id})
                                }
                            }
                        }.padding(12).background(.regularMaterial).cornerRadius(10).contentShape(Rectangle()).onTapGesture(count:2){if j.status=="Tamamlananlar"{store.reveal(j)}}
    }
}
typealias LocalState<Value> = SwiftUI.State<Value>
struct Panel:View {
    @ObservedObject var store:Store
    @LocalState private var section="Bağlantıdan İndir"
    @LocalState private var attempt=UUID()
    @LocalState private var url=""
    @LocalState private var name=""
    @LocalState private var selected=""
    @LocalState private var message=""
    @LocalState private var info:Info?
    @LocalState private var busy=false
    @LocalState private var deleteJob:Job?
    @AppStorage("folder") var folder=fm.urls(for:.downloadsDirectory,in:.userDomainMask)[0].path
    @AppStorage("limit") var limit=1
    @AppStorage("offlineHLS") var offlineHLS=false
    @AppStorage("background") var background=true
    @AppStorage("notify") var notify=true
    @AppStorage("startSound") var startSound="Kanat"
    @AppStorage("volume") var volume=0.8
    @AppStorage("sound") var sound="Sistem sesi"
    @AppStorage("theme") var theme="Sistem"
    init(store:Store,initialSection:String="Bağlantıdan İndir"){
        self.store=store
        self._section=LocalState(wrappedValue:initialSection)
    }
    var body:some View {
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:10){
                HStack{Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:42,height:42);Text("Kelebek").font(.title2.bold())}.padding(.bottom,18)
                ForEach(sections,id:\.self){s in Button{section=s}label:{Text(s).frame(maxWidth:.infinity,alignment:.leading).padding(8).background(section==s ? Color.accentColor.opacity(0.16):Color.clear).cornerRadius(7)}.buttonStyle(.plain)}
                Spacer()
                Text(packageVersion=="Geliştirme" ? "Kelebek · Geliştirme":"Kelebek v"+packageVersion+" ("+packageBuild+")").font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("kelebek-version")
            }.padding(18).frame(width:195).background(.regularMaterial)
            Divider()
            VStack(alignment:.leading,spacing:16){
                Text(section).font(.largeTitle.bold())
                if let issue=store.historyIssue{Text(issue).foregroundStyle(.orange)}
                if !store.warning.isEmpty{Text(store.warning).foregroundStyle(.orange)}
                if section=="Bağlantıdan İndir"{
                    TextField("Video bağlantısını yapıştırın",text:$url).textFieldStyle(.roundedBorder).onChange(of:url){_ in info=nil;message=""}
                    Button(busy ? "Kaliteler aranıyor…":"Kaliteleri getir"){inspect()}.disabled(busy || url.isEmpty)
                    if let result=info {
                        TextField("Dosya adı",text:$name).textFieldStyle(.roundedBorder)
                        Picker("Kalite ve format",selection:$selected){ForEach(result.formats,id:\.label){Text($0.label).tag($0.label)}}
                        Button("İndirmeyi başlat"){
                            guard let format=result.formats.first(where:{$0.label==selected}),store.add(Job(id:attempt,url:url,format:format.id,quality:selected,title:name,thumbnail:result.thumbnail,autoContainer:true)) else{return}
                            section="İndirmeler";url="";info=nil
                        }.buttonStyle(.borderedProminent)
                    }
                    Text(message).foregroundStyle(.secondary)
                    if !message.isEmpty && traceEnabled(){Button("Bu işlem için tanılama raporu oluştur"){saveDiagnosticReport(attempt.uuidString)}}
                }else if section=="Ayarlar"{
                    ScrollView(.vertical,showsIndicators:true){VStack(alignment:.leading,spacing:12){
                    Text(store.safariState).font(.callout)
                    ForEach(store.browserIssues,id:\.self){Text($0).foregroundStyle(.orange)}
                    Button("Tarayıcı bağlantılarını yenile"){store.browserIssues=store.registerForCurrentApp();store.browserTick()}
                    Picker("Görünüm",selection:$theme){ForEach(["Sistem","Açık","Koyu"],id:\.self){Text($0)}}
                    Stepper("Eş zamanlı indirme: "+String(limit),value:$limit,in:1...4)
                    Toggle("Pencere kapanınca arka planda çalış",isOn:$background)
                    DiagnosticControls()
                    Toggle("Safari HLS için Apple çevrimdışı paketini tercih et",isOn:$offlineHLS)
                    Text("Uyumlu videolar Kelebek’te oynatılır ve Apple’ın yönettiği klasörde saklanır. MKV veya MP4 için kapalı bırakın.").font(.caption)
                    Text("İndirme Bildirimleri").bold()
                    HStack{Picker("Başlangıç sesi",selection:$startSound){ForEach(["Kanat","Rüzgâr","Sessiz"],id:\.self){Text($0)}};Button("Önizle"){playCompletionSound(startSound)}}
                    Slider(value:$volume,in:0...1){Text("Ses seviyesi")}
                    HStack{Picker("Tamamlanma sesi",selection:$sound){ForEach(["Sistem sesi","Kelebek sesi","Çan","Sessiz"],id:\.self){Text($0)}};Button("Önizle"){playCompletionSound(sound)}}
                    Toggle("Tamamlanınca bildirim göster",isOn:$notify).onChange(of:notify){v in if v{UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]){ok,_ in if !ok{DispatchQueue.main.async{notify=false;message="Bildirim izni verilmedi."}}}}}
                    Text(folder).font(.callout)
                    Button("İndirme klasörünü seç"){let p=NSOpenPanel();p.canChooseDirectories=true;p.canChooseFiles=false;if p.runModal() == .OK,let u=p.url{folder=u.path}}
                    Button("Chrome eklenti klasörünü göster"){NSWorkspace.shared.selectFile(nil,inFileViewerRootedAtPath:resources.appendingPathComponent("extension").path)}
                    Button("Safari uzantı ayarlarını aç"){
                        SFSafariApplication.showPreferencesForExtension(withIdentifier:SafariStatus.identifier){error in
                            if error != nil{DispatchQueue.main.async{message="Safari → Ayarlar → Uzantılar bölümünden Kelebek’i etkinleştirin."}}
                        }
                    }
                    Button("Safari uzantı durumunu denetle"){
                        SafariStatus.query{state,error in
                            DispatchQueue.main.async{
                                if let state=state {
                                    message=state.isEnabled ? "Safari, Kelebek uzantısını etkin olarak tanıyor." : "Safari, Kelebek uzantısını tanıyor. Uzantılar ayarından etkinleştirin."
                                }else{
                                    let e=error as NSError?
                                    let detail=e.map{" (\($0.domain) \($0.code))"} ?? ""
                                    message="Safari uzantının durumunu bildiremedi"+detail+". Geliştirme paketinde imzasız uzantı iznini kontrol edin."
                                }
                            }
                        }
                    }
                    Button("Safari eşleştirme kodunu kopyala"){store.enableSafari(copy:true);message="Kodu Safari araç çubuğundaki Kelebek simgesine yapıştırın."}
                    Text(message)
                    }.padding(.trailing,8).frame(maxWidth:.infinity,alignment:.leading)}
                }else {
                    let rows=(store.receiving+store.jobs).filter{section=="İndirmeler" ? $0.status != "Tamamlananlar" : $0.status==section}
                    if rows.isEmpty{Text("Burada henüz indirme yok.").foregroundStyle(.secondary)}
                    ScrollView{VStack(spacing:12){ForEach(rows){j in
                        DownloadRow(j:j,store:store){deleteJob=j}
                        if ["Hata","Yarım Kaldı"].contains(j.status) && traceEnabled(){Button("Bu işlem için tanılama raporu oluştur"){saveDiagnosticReport(j.id.uuidString)}}
                    }}}
                }
                Spacer()
            }.padding(28).frame(maxWidth:.infinity,alignment:.leading)
        }.frame(minWidth:700,minHeight:440).accentColor(Color(red:0.12,green:0.55,blue:0.46)).preferredColorScheme(theme=="Sistem" ? nil : theme=="Koyu" ? .dark:.light)
        .sheet(item:$deleteJob){job in
            VStack(alignment:.leading,spacing:16){
                Text("İndirmeyi sil").font(.title2);Text(job.title)
                Button("Listeden Kaldır"){deleteJob=nil;store.erase(job.id,files:false)}

                if job.status=="Tamamlananlar" && job.output==nil{
                    Text("Eski kayıtta konum yok. Dosyayı doğrulamak için önce seçin.")
                    Button("Dosyayı seç"){if store.locateLegacy(job.id){deleteJob=store.jobs.first{$0.id==job.id}}}
                }else{
                    if let path=job.output?.path{Text(path).font(.caption)}
                    Button("Dosyayla Birlikte Sil",role:.destructive){deleteJob=nil;store.erase(job.id,files:true)}
                }
                Button("Vazgeç"){deleteJob=nil}
            }.padding(24).frame(minWidth:310)
        }
    }
    func inspect(){
        let operation=UUID();attempt=operation
        let input:String
        do {input=try SocialLink.input(url).absoluteString}
        catch {message=error.localizedDescription;return}
        url=input;busy=true;message="";info=nil
        DispatchQueue.global().async{
            let result=Result{try probe(checked(input),operation:operation.uuidString,events:[["stage":"discovery","result":"seen","method":"direct","browser":"Desktop","url":input]])}
            DispatchQueue.main.async{busy=false;guard url==input else{return}
                switch result{case .success(let r) where !r.sources.isEmpty:message="Sayfa bir medya listesi döndürdü. Tarayıcıdaki oynatıcıdan bir kaynak seçin."
                case .success(let r):info=r;name=r.title;selected=r.formats.first?.label ?? ""
                case .failure(let e):message=(e as? Problem)?.message ?? "Video bilgileri okunamadı."}
            }
        }
    }
}
final class Delegate:NSObject,NSApplicationDelegate {
    var window:NSWindow!,item:NSStatusItem!,store:Store!
    private var storeLock:Int32 = -1
    func applicationDidFinishLaunching(_ n:Notification){
        do{try mkdir(support)}catch{logFailure("Veri klasörü",error)}
        storeLock=open(support.appendingPathComponent("desktop.lock").path,O_CREAT|O_RDWR|O_NOFOLLOW,0o600)
        if storeLock>=0,flock(storeLock,LOCK_EX|LOCK_NB) != 0 {
            let alert=NSAlert();alert.messageText="Kelebek zaten açık"
            alert.informativeText="Önce açık Kelebek penceresinden uygulamadan çıkın. Ardından kullanmak istediğiniz sürümü açın."
            alert.runModal();NSApp.terminate(nil);return
        }
        UserDefaults.standard.register(defaults:["background":true,"limit":1,"notify":true])
        if UserDefaults.standard.bool(forKey:"notify"){UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]){_,_ in}}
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
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        guard let store=store,!store.active.isEmpty else{return .terminateNow}
        store.stopAll();return .terminateLater
    }
    @objc func reveal(){window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{if window != nil{reveal()};return true}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{!UserDefaults.standard.bool(forKey:"background")}
}

private var currentSound:NSSound?
func playCompletionSound(_ choice:String){
    guard choice != "Sessiz" else{return}
    let names=["Kanat":"kanat","Rüzgâr":"ruzgar","Çan":"zil","Kelebek sesi":"kelebek"]
    let url=Bundle.main.url(forResource:names[choice] ?? "zil",withExtension:"wav")
    let custom=url.flatMap{NSSound(contentsOf:$0,byReference:false)}
    let effect=choice=="Sistem sesi" ? (NSSound(named:"Glass") ?? custom) : custom
    currentSound?.stop()
    currentSound=effect
    effect?.volume=(UserDefaults.standard.object(forKey:"volume") as? NSNumber)?.floatValue ?? 0.8
    effect?.play()
}

private func saveDiagnosticReport(_ op:String){
    let panel=NSSavePanel();panel.allowedContentTypes=[.zip]
    panel.nameFieldStringValue="Kelebek-Tanilama-"+String(op.prefix(8))+".zip"
    guard panel.runModal() == .OK,let file=panel.url else{return}
    DispatchQueue.global(qos:.utility).async{
        do{
            _=try traceCommand(["action":"report","op":op,"target":file.path,"ffmpeg":ffmpeg() ?? ""])
            DispatchQueue.main.async{NSWorkspace.shared.activateFileViewerSelecting([file])}
        }catch{DispatchQueue.main.async{let alert=NSAlert();alert.messageText="Bu işlem için kayıt bulunamadı veya ZIP yazılamadı.";alert.runModal()}}
    }
}
private struct DiagnosticControls:View {
    @LocalState var enabled=traceEnabled()
    @LocalState var operations=[[String:String]]()
    @LocalState var selected=""
    @LocalState var detail=""
    var body:some View{
        VStack(alignment:.leading){
            Text("Gelişmiş → Hata Ayıklama").bold()
            Toggle("Ayrıntılı log kaydı",isOn:$enabled).onChange(of:enabled){value in
                do{_=try traceCommand(["action":"toggle","on":value]);refresh()}
                catch{detail="Tanılama tercihi kaydedilemedi.";enabled=traceEnabled()}
            }
            Button("Son tanılama kayıtlarını görüntüle"){refresh()}
            if !operations.isEmpty{
                Picker("İşlem",selection:$selected){
                    ForEach(operations,id:\.self){row in Text((row["label"] ?? "")+" · "+String((row["id"] ?? "").prefix(8))).tag(row["id"] ?? "")}
                }.onChange(of:selected){_ in show()}
                Button("Tanılama Raporu Oluştur"){saveDiagnosticReport(selected)}
            }
            if !detail.isEmpty{Text(detail).font(.caption).textSelection(.enabled)}
            Button("Eski logları temizle"){
                do{_=try traceCommand(["action":"clear"]);refresh()}catch{detail="Kayıtlar temizlenemedi."}
            }
        }
    }
    func refresh(){
        do{operations=try traceCommand(["action":"list"]) as? [[String:String]] ?? []
            selected=operations.first?["id"] ?? "";show()
        }catch{detail="Tanılama listesi okunamadı."}
    }
    func show(){
        guard !selected.isEmpty else{detail="Henüz kayıt yok.";return}
        let rows=(try? traceCommand(["action":"view","op":selected])) as? [[String:Any]] ?? []
        detail=rows.suffix(8).map{row in ["time","stage","result","reason","source"].compactMap{row[$0] as? String}.joined(separator:" · ")}.joined(separator:"\n")
    }
}
