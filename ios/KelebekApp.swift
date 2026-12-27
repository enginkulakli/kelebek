import SwiftUI
import AVKit
import AVFAudio
import Photos
import UserNotifications

final class AppDelegate:NSObject,UIApplicationDelegate,UNUserNotificationCenterDelegate {
    func application(_ application:UIApplication,didFinishLaunchingWithOptions options:[UIApplication.LaunchOptionsKey:Any]?=nil)->Bool {
        Transfers.shared.registerRefresh()
        UNUserNotificationCenter.current().delegate=self
        return true
    }
    func application(_ application:UIApplication,handleEventsForBackgroundURLSession identifier:String,completionHandler:@escaping ()->Void) {
        Transfers.shared.backgroundCompletion(identifier,completionHandler)
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,
                                withCompletionHandler handler:@escaping(UNNotificationPresentationOptions)->Void) {
        handler([.banner,.sound])
    }
}

@main struct KelebekApp:App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var transfers=Transfers.shared
    @Environment(\.scenePhase) var phase
    var body:some Scene {
        WindowGroup {
            Home().environmentObject(transfers)
                .tint(Color(uiColor:UIColor { traits in traits.userInterfaceStyle == .dark ? UIColor(red:0.44,green:0.97,blue:0.72,alpha:1) : UIColor(red:0.01,green:0.35,blue:0.25,alpha:1) }))
                .onChange(of:phase){_,next in if next == .background {transfers.enterBackground()}else if next == .active {transfers.refreshTransfers()}else{transfers.flush()}}
        }
    }
}

private typealias LocalState<Value> = SwiftUI.State<Value>
private struct Home:View {
    @EnvironmentObject private var transfers:Transfers
    @Environment(\.scenePhase) private var phase
    @LocalState private var tab=0
    @LocalState private var inbox=[(URL,URL)]()
    @FocusState private var editingLink:Bool
    @LocalState private var text=""
    @LocalState private var choices=[MediaChoice]()
    @LocalState private var selected:URL?
    @LocalState private var message=""
    @LocalState private var busy=false
    @LocalState private var request:Task<Void,Never>?
    @LocalState private var inspected=""
    @LocalState private var playing:Download?
    @LocalState private var deleting:Download?
    @LocalState private var exporting:Download?
    @LocalState private var photoResult=""
    var body:some View {
        TabView(selection:$tab) {
            NavigationStack {
                List {
                    if !inbox.isEmpty {
                        Section("Safari’den gelenler") {
                            ForEach(inbox,id:\.0){entry in
                                Button {text=entry.1.absoluteString;inspect(text)}
                                label:{Label((entry.1.host ?? "Video") + (SocialLink.site(entry.1) == .instagram ? " · "+entry.1.lastPathComponent : ""),systemImage:"safari").lineLimit(1)}
                                .swipeActions {Button("Kaldır",role:.destructive){consume(entry.1)}}
                            }
                        }
                    }
                    Section {
                        TextField("Video veya gönderi bağlantısı",text:$text,axis:.vertical)
                            .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never).lineLimit(1...3)
                            .focused($editingLink)
                            .onChange(of:text) { old,value in
                                if editingLink, value.count > old.count+1, (try? SocialLink.input(value)) != nil {editingLink=false}
                                if value != inspected {request?.cancel();busy=false;choices=[];message=""}
                            }
                        HStack {
                            PasteButton(payloadType:String.self){values in if let raw=values.first{text=raw;inspect(raw)}}
                                .labelStyle(.iconOnly).accessibilityLabel("Bağlantıyı yapıştır")
                            Button {inspect(text)} label:{
                                if busy {ProgressView().frame(maxWidth:.infinity)}
                                else {Label("Kaliteleri getir",systemImage:"magnifyingglass").frame(maxWidth:.infinity)}
                            }.buttonStyle(.bordered).disabled(text.isEmpty || busy)
                        }
                        if !message.isEmpty {Text(message).font(.callout).foregroundStyle(.secondary)}
                        if !choices.isEmpty {
                            Picker("Kalite",selection:$selected){
                                ForEach(choices){item in Text(item.label).tag(Optional(item.url))}
                            }
                            Button {start()} label:{Label("İndirmeyi başlat",systemImage:"arrow.down.circle.fill").frame(maxWidth:.infinity)}
                                .buttonStyle(.borderedProminent).disabled(!transfers.ready || selected==nil)
                        }
                    } header:{Text("Bağlantıdan indir")} footer:{
                        Text("Yalnızca indirme izniniz olan videoları kaydedin. Şifreli içerikler desteklenmez.")
                    }
                    if !transfers.warning.isEmpty {Text(transfers.warning).foregroundStyle(.orange)}
                    let active=transfers.jobs.filter{$0.phase != .done}
                    if active.isEmpty {
                        ContentUnavailableView("Etkin indirme yok",systemImage:"arrow.down.to.line",
                            description:Text("Bir bağlantı yapıştırın veya Safari’de Paylaş menüsünden Kelebek’i seçin."))
                            .listRowBackground(Color.clear)
                    } else {Section("İndirmeler"){ForEach(active){row in transfer(row)}}}
                }
                .scrollDismissesKeyboard(.immediately)
                .toolbar {
                    ToolbarItemGroup(placement:.keyboard) {
                        Spacer()
                        Button("Bitti"){editingLink=false}
                    }
                }
                .navigationTitle("Kelebek")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        let info = Bundle.main.infoDictionary
                        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
                        let build = info?["CFBundleVersion"] as? String ?? "–"
                        Text("\(version) (\(build))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.tabItem{Label("İndirmeler",systemImage:"arrow.down.circle")}.tag(0)
            NavigationStack {
                let done=transfers.jobs.filter{$0.phase == .done}
                List(done){row in
                    VStack(alignment:.leading,spacing:12) {
                        Button {playing=row} label:{
                            HStack {
                                Image(systemName:"play.circle.fill").font(.largeTitle)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(row.title).font(.headline).lineLimit(2)
                                    Text(row.quality+" · "+TransferSample.amount(Double(row.sample.bytes))).font(.caption)
                                    if let date=row.completed {Text(date,style:.date).font(.caption).foregroundStyle(.secondary)}
                                }
                            }
                        }
                        HStack(spacing:24) {
                            if row.offlinePackage != nil {
                                Button("MP4 olarak yeniden indir"){transfers.makeMP4(row.id)}
                            } else {
                            ShareLink(item:row.file){Label("Paylaş",systemImage:"square.and.arrow.up")}
                            Button {exporting=row} label:{Label("Dosyalar",systemImage:"folder")}
                            Button {photos(row)} label:{Label("Fotoğraflar",systemImage:"photo")}
                            }
                            Spacer()
                            Button(role:.destructive){deleting=row} label:{Label("Sil",systemImage:"trash")}
                        }.labelStyle(.iconOnly).font(.title3)
                    }.buttonStyle(.borderless).padding(.vertical,6)
                }
                .overlay {if done.isEmpty {ContentUnavailableView("Henüz video yok",systemImage:"film",description:Text("Tamamlanan videolar burada görünür."))}}
                .navigationTitle("Tamamlananlar")
            }.tabItem{Label("Geçmiş",systemImage:"clock")}.tag(1)
        }
        .onAppear {refresh()}
        .onChange(of:phase){_,p in if p == .active {refresh()}}
        .sheet(item:$playing){row in Player(file:row.offlinePackage ?? row.file)}
        .sheet(item:$exporting){row in Exporter(url:row.file)}
        .alert("Fotoğraflar",isPresented:Binding(get:{!photoResult.isEmpty},set:{if !$0 {photoResult=""}})){
            Button("Tamam"){photoResult=""}
        } message:{Text(photoResult)}
        .confirmationDialog("Video ve indirme kaydı silinsin mi?",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting=nil}}),titleVisibility:.visible,presenting:deleting){row in
            Button("Kelebek’ten sil",role:.destructive){transfers.remove(row.id)}
        }
    }
    private func transfer(_ row:Download)->some View {
        VStack(alignment:.leading,spacing:8) {
            Text(row.title).font(.headline).lineLimit(2)
            HStack {
                Text(row.phase.rawValue)
                Spacer()
                if row.partIndex==nil,let f=row.sample.fraction {Text("%\(Int(f*100))").monospacedDigit()}
            }.font(.subheadline)
            if row.partIndex != nil,let fraction=row.downloadFraction {
                ProgressView(value:fraction)
                Text(String(format:"%%%.1f",100*fraction)).font(.caption)
            }else if let f=row.sample.fraction {ProgressView(value:f)}else if row.phase == .active {ProgressView()}
            Text(row.phase == .active ? (row.partIndex != nil ? row.sample.detail.replacingOccurrences(of:" / ",with:" / ≈").replacingOccurrences(of:"Kalan ",with:"Kalan ≈"):row.sample.detail):TransferSample.amount(Double(row.sample.bytes))+" · "+row.quality)
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if row.processingExpired==true && row.phase == .active {
                Text("iOS ek çalışma süresini sonlandırdı. İndirme görevi hâlâ etkin.").font(.caption)
            }
            if !row.note.isEmpty {Text(row.note).font(.caption)}
            HStack {
                if [.active,.retry].contains(row.phase) {Button("Duraklat"){transfers.pause(row.id)}}
                if (row.vodDuration==nil || row.partIndex != nil) && [.paused,.failed].contains(row.phase) {Button("Devam et"){transfers.resume(row.id)}}
                if [.active,.retry,.paused,.failed].contains(row.phase) {Button("İptal",role:.destructive){transfers.cancel(row.id)}}
                if row.phase == .cancelled {Button("Kaydı kaldır"){transfers.remove(row.id)}}
            }.buttonStyle(.bordered).controlSize(.small)
        }.padding(.vertical,6)
    }
    private func refresh(){
        transfers.importSafari()
        var seen=Set<URL>()
        inbox=Inbox.pending().filter{seen.insert($0.1).inserted}
        if !inbox.isEmpty && text.isEmpty {tab=0}
    }
    private func consume(_ url:URL) {
        for entry in Inbox.pending() where entry.1==Inbox.canonical(url) {try? FileManager.default.removeItem(at:entry.0)}
        var seen=Set<URL>()
        inbox=Inbox.pending().filter{seen.insert($0.1).inserted}
    }
    private func inspect(_ raw:String) {
        editingLink=false
        request?.cancel();inspected=raw;choices=[];busy=true;message=""
        request=Task{
            defer {if !Task.isCancelled {busy=false}}
            do {
                let result=try await Resolver.resolve(raw)
                guard !Task.isCancelled else{return}
                choices=result;selected=result.first?.url
            }catch{if !Task.isCancelled {message=(error as? Problem)?.message ?? "Video bilgisi alınamadı. Bağlantıyı kontrol edin."}}
        }
    }
    private func start() {
        guard let pick=choices.first(where:{$0.url==selected}),let u=try? SocialLink.input(text) else{return}
        transfers.warning=""
        transfers.add(Inbox.canonical(u),pick)
        guard transfers.warning.isEmpty else{return}
        consume(u);text="";choices=[];message=""
        Task{_ = try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])}
    }
    private func photos(_ row:Download) {
        Task{
            guard await PHPhotoLibrary.requestAuthorization(for:.addOnly) == .authorized else {
                photoResult="Fotoğraflar’a ekleme izni gerekiyor.";return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with:.video,fileURL:row.file,options:nil)
                }
                photoResult="Video kaydedildi."
            } catch {photoResult="Bu video kaydedilemedi. Dosyalar’a aktarabilirsiniz."}
        }
    }
}

private struct Exporter:UIViewControllerRepresentable {
    let url:URL
    func makeUIViewController(context:Context)->UIDocumentPickerViewController {UIDocumentPickerViewController(forExporting:[url],asCopy:true)}
    func updateUIViewController(_ controller:UIDocumentPickerViewController,context:Context){}
}
private struct Player:View {
    @LocalState private var player:AVPlayer
    init(file:URL){_player=LocalState(initialValue:AVPlayer(url:file))}
    @LocalState private var audioError=false
    private func play() {
        let session=AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback,mode:.moviePlayback)
            try session.setActive(true)
            player.play()
        } catch {
            audioError=true
        }
    }
    var body:some View {
        VideoPlayer(player:player)
            .onAppear {play()}
            .onDisappear {
                player.pause()
                try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            }
            .alert("Video sesi başlatılamadı",isPresented:$audioError) {
                Button("Yeniden dene"){play()}
                Button("Sessiz oynat"){player.isMuted=true;player.play()}
            }
    }
}
