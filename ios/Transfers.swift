import BackgroundTasks
import Foundation
import AVFoundation
import UIKit
import UserNotifications

enum Phase:String,Codable {
    case active="İndiriliyor", paused="Duraklatıldı", retry="Bağlantı bekleniyor", checking="Doğrulanıyor"
    case failed="Yarım kaldı", cancelled="İptal edildi", done="Tamamlandı"
}
struct Download:Identifiable,Codable {
    var id=UUID()
    let source:URL
    var url:URL
    var audioURL:URL?
    var playerOrigin:String?
    var fetchingAudio:Bool?
    var vodDuration:Double?
    var partIndex:Int?
    var partCount:Int?
    var savedBytes:Int64?
    var nativeID:UUID?
    var packagePath:String?
    var nativeFraction:Double?
    var offlinePackage:URL? {
        guard let path=packagePath else{return nil}
        let home=URL(fileURLWithPath:NSHomeDirectory(),isDirectory:true)
        let file=home.appendingPathComponent(path).standardizedFileURL
        guard file.path.hasPrefix(home.path+"/"),file.pathExtension=="movpkg" else{return nil}
        return file
    }
    var downloadFraction:Double? {
        if let f=nativeFraction {return f}
        if let n=partIndex,let count=partCount,count>0 {
            return min(1,Double(n+(bufferedParts?.count ?? 0))/Double(count))
        }
        guard let f=sample.fraction else{return nil}
        if audioURL != nil {return fetchingAudio==true ? 0.9+0.1*f:0.9*f}
        return f
    }
    var activityLabel:String {
        if phase == .checking {return "Video doğrulanıyor"}
        guard let f=downloadFraction else{return "Video indiriliyor"}
        return "%"+String(min(99,Int(f*100)))+" · Video indiriliyor"
    }
    var processingExpired:Bool?
    var bufferedParts:[Int:Int64]?
    var folder:URL {Transfers.root.appendingPathComponent(id.uuidString+".hls",isDirectory:true)}
    var videoPart:URL {file.appendingPathExtension("video.mp4")}
    var audioPart:URL {file.appendingPathExtension("audio.m4a")}
    var merged:URL {file.appendingPathExtension("merged.mp4")}
    func cleanParts() {
        for path in [videoPart,audioPart,merged] {try? FileManager.default.removeItem(at:path)}
    }
    let quality:String
    let height:Int
    var title:String
    var phase:Phase = .active
    var sample=TransferSample(bytes:0,total:nil,speed:0)
    var attempts=0
    var note=""
    var completed:Date?
    var file:URL {
        let ext=["mov","m4v"].contains(url.pathExtension.lowercased()) ? url.pathExtension.lowercased() : "mp4"
        return Transfers.root.appendingPathComponent(id.uuidString+"."+ext)
    }
    var resumeFile:URL {Transfers.root.appendingPathComponent(id.uuidString+".resume")}
}

final class Transfers:NSObject,ObservableObject,URLSessionDownloadDelegate,@unchecked Sendable {
    static let shared=Transfers()
    static let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("Kelebek",isDirectory:true)
    private let state=Transfers.root.appendingPathComponent("history.json")
    private let fm=FileManager.default
    @Published private(set) var jobs=[Download]()
    @Published var warning=""
    @Published private(set) var ready=false
    private var writable=true
    private var lastSave=Date.distantPast
    private var plans=[UUID:HLSPlan]()
    private var meters=[UUID:RateMeter]()
    private var tasks=[UUID:URLSessionDownloadTask]()
    private var backgroundQueue=false
    private static let windowSize=128
    private var ahead=[UUID:[Int:URLSessionDownloadTask]]()
    private struct Pipeline {
        var limit=3
        var began=ProcessInfo.processInfo.systemUptime
        var bytes:Int64=0
        var parts=0
        var previous=0.0
        var hold=0
        mutating func completed(_ size:Int64,now:TimeInterval=ProcessInfo.processInfo.systemUptime) {
            bytes+=size
            parts+=1
            let elapsed=now-began
            guard parts>=limit,elapsed>=0.25 else{return}
            let rate=Double(bytes)/elapsed
            if elapsed>30 {
                previous=0
            } else {
                // Compare aggregate throughput, never cancel healthy requests.
                if previous>0 && rate<previous*0.70 {
                    limit=max(2,limit-1)
                    hold=2
                } else if hold>0 {hold-=1}
                else if previous==0 || rate>=previous*1.05 {limit=min(6,limit+1)}
                else if rate>=previous*0.95 && limit<6 {limit+=1;hold=1}
                previous=rate
            }
            began=now;parts=0;bytes=0
        }
    }
    private var pipeline=[UUID:Pipeline]()
    private var serial=Set<UUID>()
    private var retryParallelAt=[UUID:Int]()
    private var retriedParallel=Set<UUID>()
    private var checking=Set<UUID>()
    private var verificationTasks=[UUID:Task<Void,Never>]()
    private var timeGrants=[UUID:UIBackgroundTaskIdentifier]()
    private var stopping=Set<UUID>()
    private var session:URLSession!
    private var completion:(()->Void)?
    private var finishedEvents=false

    private let native=OfflineHLS()
    override private init() {
        super.init()
        do {
            try fm.createDirectory(at:Self.root,withIntermediateDirectories:true)
            if fm.fileExists(atPath:state.path) {jobs=try JSONDecoder().decode([Download].self,from:Data(contentsOf:state))}
        }catch{writable=false;warning="Geçmiş okunamadı. Kayıtlar korundu.";return}
        backgroundQueue=UIApplication.shared.applicationState == .background
        let config=URLSessionConfiguration.background(withIdentifier:"tr.kelebek.indir.mobile.downloads.v1")
        config.sessionSendsLaunchEvents=true
        config.isDiscretionary=false
        config.httpShouldSetCookies=false
        config.urlCredentialStorage=nil
        config.httpMaximumConnectionsPerHost=6
        config.timeoutIntervalForResource=86400
        session=URLSession(configuration:config,delegate:self,delegateQueue:.main)
        native.owner=self
        native.restore { self.session.getAllTasks { list in
            DispatchQueue.main.async { self.restore(list) }
        }}

    }

    private func restore(_ list:[URLSessionTask]) {
        for case let task as URLSessionDownloadTask in list {
            guard let id=jobID(task),let i=index(id),
                  [.active,.retry].contains(jobs[i].phase),task.state != .completed,task.state != .canceling else{continue}
            if let n=partNumber(task),let first=jobs[i].partIndex,n != first {
                guard n>first,n<min(first+Self.windowSize,jobs[i].partCount ?? 0),jobs[i].bufferedParts?[n]==nil else{task.cancel();continue}
                if let old=ahead[id]?[n],old !== task {task.cancel();continue}
                ahead[id,default:[:]][n]=task
            } else {
                if let current=tasks[id],current !== task {task.cancel();continue}
                tasks[id]=task
            }
            if task.state == .suspended {task.resume()}
        }
        for row in jobs {
            guard let i=index(row.id) else {continue}
            if let key=row.nativeID {
                if native.running[key] != nil || native.verifying.contains(key) {continue}
                if row.offlinePackage != nil {nativeFinished(key,nil)}
                else if row.phase != .paused {fallback(i)}
                continue
            }
            if row.phase == .checking {validate(row.id)}
            if row.phase == .done && !fm.fileExists(atPath:(row.offlinePackage ?? row.file).path) {
                jobs[i].phase = .failed;jobs[i].note="Dosya bulunamadı."
            }
            if [.active,.retry].contains(row.phase) && tasks[row.id]==nil {
                // Recover only an interrupted active job. Never restart paused or cancelled work.
                let resumable=row.partIndex != nil || fm.fileExists(atPath:row.resumeFile.path)
                failure(i,"Aktarım kesildi. Devam ettirebilirsiniz.",transient:resumable)
            }
        }
        ready=true
        native.finishEvents()
        for row in jobs where row.partIndex != nil && tasks[row.id] != nil {prefetch(row)}
        if refreshing != nil || UIApplication.shared.applicationState == .active {refreshTransfers()}
        importSafari()
        save()
        finishEvents()
        #if DEBUG && targetEnvironment(simulator)
        if let fixture=ProcessInfo.processInfo.environment["KELEBEK_SIM_TEST"],let url=URL(string:fixture),
           url.host=="127.0.0.1",url.scheme=="http",url.user==nil,url.password==nil {
            #if KELEBEK_ENGINE
            if url.lastPathComponent=="check.mp4" {Resolver.testEmbeddedEngine(Self.root)}
            #endif
            if !jobs.contains(where:{$0.source==url}) {add(url,MediaChoice(url:url,label:"Simülatör",height:0))}
            if let row=jobs.first(where:{$0.source==url}),url.lastPathComponent=="controls.mp4" {
                if row.phase == .paused {resume(row.id)}
                else if row.phase == .active && row.sample.bytes==0 {
                    Task { @MainActor in
                        while let i=index(row.id),jobs[i].phase == .active {
                            if jobs[i].sample.bytes > 64*1024 {pause(row.id);break}
                            try? await Task.sleep(nanoseconds:100_000_000)
                        }
                    }
                }
            }
            if url.lastPathComponent=="cancel.mp4",let row=jobs.first(where:{$0.source==url}) {cancel(row.id)}
        }
        #endif
    }

    private func index(_ id:UUID)->Int? {jobs.firstIndex{$0.id==id}}
    @discardableResult private func save()->Bool {
        guard writable else{return false}
        do {
            try JSONEncoder().encode(jobs).write(to:state,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
            lastSave=Date()
            return true
        }catch{warning="İndirme geçmişi kaydedilemedi.";return false}
    }
    func importSafari(){
        guard ready,writable,let folder=try? Inbox.folder(),
              let dirs=try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) else{return}
        for dir in dirs {
            if dir.pathExtension=="partial",let modified=try? dir.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
               modified.timeIntervalSinceNow < -86400 {try? fm.removeItem(at:dir)}
            guard dir.pathExtension=="ready" else{continue}
            do {
                let info=try JSONDecoder().decode(SafariVOD.self,from:Data(contentsOf:dir.appendingPathComponent("info.json")))
                guard info.id.uuidString==dir.deletingPathExtension().lastPathComponent else{continue}
                if index(info.id) != nil {try? fm.removeItem(at:dir);continue}
                var row=Download(id:info.id,source:info.origin,url:info.origin,audioURL:info.tracks==2 ? info.origin:nil,
                    vodDuration:info.duration,quality:info.height>0 ? "\(info.height)p · HLS":"HLS",height:info.height,title:info.origin.host ?? "Safari")
                if info.plan==true {
                    let plan=try HLSPlan.read(dir,origin:info.origin)
                    let first=plan.url(0)
                    if jobs.contains(where:{$0.url==first && $0.phase != .cancelled && $0.phase != .done}){
                        try fm.removeItem(at:dir);warning="Bu indirme zaten listede.";continue
                    }
                    row.url=first
                    row.audioURL=plan.tracks.count==2 ? plan.tracks[1].urls[0]:nil
                    row.partIndex=0;row.partCount=plan.count;row.savedBytes=0
                    try fm.createDirectory(at:row.folder,withIntermediateDirectories:true)
                    try Data(contentsOf:dir.appendingPathComponent("0")).write(to:row.folder.appendingPathComponent("0"),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
                    jobs.insert(row,at:0)
                    guard save() else{jobs.removeFirst();return}
                    plans[row.id]=plan
                    try? fm.removeItem(at:dir)
                    if !startNative(row,plan) {start(row.id)}
                    continue
                }
                for i in 0..<info.tracks {
                    let source=dir.appendingPathComponent(String(i))
                    let dest=i==0 ? row.videoPart:row.audioPart
                    guard try source.resourceValues(forKeys:[.fileSizeKey]).fileSize==Int(info.sizes[i]) else{throw Problem("Eksik parça")}
                    if fm.fileExists(atPath:dest.path){try fm.removeItem(at:dest)}
                    try fm.copyItem(at:source,to:dest)
                }
                row.phase = .checking
                jobs.insert(row,at:0)
                guard save() else{jobs.removeFirst();return}
                try? fm.removeItem(at:dir)
                validate(row.id)
            }catch{warning="Safari aktarımı alınamadı. Depolama alanını kontrol edin."}
        }
    }
    private static let refreshID="tr.kelebek.indir.mobile.refresh"
    private var refreshing:BGAppRefreshTask?
    private var continuing=[UUID:BGTask]()
    private var registered=Set<UUID>()
    private var requested=Set<UUID>()
    private var pendingRefresh=false

    func registerRefresh(){
        BGTaskScheduler.shared.register(forTaskWithIdentifier:Self.refreshID,using:.main){ [weak self] task in
            guard let self,let refresh=task as? BGAppRefreshTask else{task.setTaskCompleted(success:false);return}
            self.pendingRefresh=false
            self.refreshing=refresh
            refresh.expirationHandler={ [weak self] in
                DispatchQueue.main.async {self?.endRefresh(false)}
            }
            if self.ready {self.refreshTransfers()}
        }
    }
    private func endRefresh(_ success:Bool){
        guard let task=refreshing else{return}
        refreshing=nil
        task.setTaskCompleted(success:success)
        scheduleRefresh()
    }
    private func scheduleRefresh(){
        guard !pendingRefresh,jobs.contains(where:{[.active,.retry,.checking].contains($0.phase)}) else{return}
        let request=BGAppRefreshTaskRequest(identifier:Self.refreshID)
        request.earliestBeginDate=Date(timeIntervalSinceNow:900)
        do{try BGTaskScheduler.shared.submit(request);pendingRefresh=true}
        catch{pendingRefresh=false} // URLSession works independently of refresh permission.
    }
    func refreshTransfers(){
        native.sample()
        backgroundQueue=UIApplication.shared.applicationState == .background
        guard ready else{return}
        for (id,task) in tasks {
            guard let i=index(id),[.active,.retry].contains(jobs[i].phase) else{continue}
            if task.state == .suspended {task.resume()}
            let received=task.countOfBytesReceived
            if task.state == .running {
                if (jobs[i].partIndex == nil ? received:self.received(jobs[i]))>jobs[i].sample.bytes {
                    urlSession(session,downloadTask:task,didWriteData:0,totalBytesWritten:received,
                               totalBytesExpectedToWrite:task.countOfBytesExpectedToReceive)
                }
            }
            requestTime(id)
        }
        continueChecks()
        save()
        if checking.isEmpty {endRefresh(true)}
    }
    private func requestTime(_ id:UUID){
        guard #available(iOS 26.0,*),UIApplication.shared.applicationState != .background,
              !requested.contains(id),let i=index(id),[.active,.retry,.checking].contains(jobs[i].phase) else{return}
        let name="tr.kelebek.indir.mobile.transfer."+id.uuidString
        let scheduler=BGTaskScheduler.shared
        if !registered.contains(id) {
            guard scheduler.register(forTaskWithIdentifier:name,using:.main,launchHandler:{ [weak self] task in
                guard let self,self.requested.contains(id),let active=task as? BGContinuedProcessingTask else{
                    task.setTaskCompleted(success:false);return
                }
                self.continuing[id]=active
                active.expirationHandler={ [weak self,weak active] in
                    DispatchQueue.main.async {
                        guard let self,let active,self.continuing[id] === active else{return}
                        self.markExpiration(id)
                        self.finishTime(id,false)
                        // The processing grant is separate from the background
                        // URLSession. Only an explicit user pause cancels its task.
                        self.enterBackgroundIfNeeded()
                    }
                }
                self.report(id)
            }) else{return}
            registered.insert(id)
        }
        let request=BGContinuedProcessingTaskRequest(identifier:name,title:"Kelebek",subtitle:jobs[i].activityLabel)
        request.strategy = .fail
        requested.insert(id)
        do{try scheduler.submit(request)}catch{requested.remove(id)}
    }
    private func finishTime(_ id:UUID,_ success:Bool){
        requested.remove(id)
        guard let task=continuing.removeValue(forKey:id) else{return}
        if #available(iOS 26.0,*),success,let active=task as? BGContinuedProcessingTask {
            active.progress.completedUnitCount=active.progress.totalUnitCount
        }
        task.setTaskCompleted(success:success)
    }
    private func report(_ id:UUID){
        guard #available(iOS 26.0,*),let task=continuing[id] as? BGContinuedProcessingTask,let i=index(id) else{return}
        let row=jobs[i]
        let progress=task.progress
        if progress.totalUnitCount != 10000 {progress.totalUnitCount=10000}
        let subtitle=row.activityLabel
        if task.subtitle != subtitle {task.updateTitle("Kelebek",subtitle:subtitle)}
        let value=row.phase == .checking ? 9900:min(9900,Int64((row.downloadFraction ?? 0)*10000))
        var units=value
        if let total=row.partCount,total>0,row.phase == .active {
            let running=Array(ahead[id]?.values ?? [:].values)+[tasks[id]].compactMap{$0}
            let partial=running.reduce(0.0){ sum,t in
                let expected=t.countOfBytesExpectedToReceive
                guard expected>0 else{return sum}
                return sum+min(0.99,Double(max(0,t.countOfBytesReceived))/Double(expected))
            }
            units=min(9900,units+Int64(partial*10000/Double(total)))
        }
        if units>progress.completedUnitCount {progress.completedUnitCount=units}
    }

    private func markExpiration(_ id:UUID){
        guard let i=index(id),tasks[id] != nil else{return}
        jobs[i].processingExpired=true
    }
    private func enterBackgroundIfNeeded(){
        if UIApplication.shared.applicationState == .background {enterBackground()}
        else {flush()}
    }
    func enterBackground(){
        native.sample()
        backgroundQueue=true
        for row in jobs where row.phase == .active && row.partIndex != nil && tasks[row.id] != nil {
            prefetch(row)
        }
        flush()
    }
    func flush(){save();scheduleRefresh()}
    func add(_ source:URL,_ choice:MediaChoice) {
        guard ready,writable else{return}
        if jobs.contains(where:{$0.phase != .cancelled && $0.phase != .done && ($0.url==choice.url || ($0.source==source && $0.quality==choice.label))}) {
            warning="Bu indirme zaten listede.";return
        }
        let name=SocialLink.site(source)?.rawValue ?? source.deletingPathExtension().lastPathComponent
        let origin=source==choice.url ? Inbox.playerOrigin(for:source):nil
        let job=Download(source:source,url:choice.url,audioURL:choice.audioURL,playerOrigin:origin,quality:choice.label,height:choice.height,title:name.isEmpty ? "Video" : String(name.prefix(90)))
        jobs.insert(job,at:0)
        guard save() else {jobs.removeFirst();return}
        start(job.id)
    }

    private func jobID(_ task:URLSessionTask)->UUID? {
        guard let raw=task.taskDescription?.split(separator:":").first else{return nil}
        return UUID(uuidString:String(raw))
    }
    private func partNumber(_ task:URLSessionTask)->Int? {
        guard let fields=task.taskDescription?.split(separator:":"),fields.count==2 else{return nil}
        return Int(fields[1])
    }
    private func partRequest(_ row:Download,_ plan:HLSPlan,_ n:Int)->URLRequest {
        var request=URLRequest(url:plan.url(n))
        if let r=plan.span(n){request.setValue("bytes=\(r.start)-\(r.end)",forHTTPHeaderField:"Range")}
        if let root=Inbox.playerRoot(row.source.absoluteString) {
            request.setValue(root,forHTTPHeaderField:"Referer")
        }
        if plan.url(n).host != row.source.host || plan.url(n).port != row.source.port {
            request.setValue(row.source.absoluteString,forHTTPHeaderField:"Origin")
        }
        request.httpShouldHandleCookies=false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }
    private func stopAhead(_ id:UUID){
        ahead.removeValue(forKey:id)?.values.forEach{$0.cancel()}
    }
    private func slowDown(_ row:Download,temporary:Bool){
        let id=row.id
        pipeline[id]=Pipeline(limit:2)
        serial.insert(id)
        retryParallelAt[id]=nil
        if temporary,let first=row.partIndex,retriedParallel.insert(id).inserted {
            retryParallelAt[id]=first+3
        }
        stopAhead(id)
    }
    private func clearLimits(_ id:UUID){
        pipeline[id]=nil
        serial.remove(id)
        retryParallelAt[id]=nil
        retriedParallel.remove(id)
    }
    private func prefetch(_ row:Download){
        let id=row.id
        if let threshold=retryParallelAt[id],let first=row.partIndex,first>=threshold {
            serial.remove(id)
            retryParallelAt[id]=nil
        }
        if pipeline[id]==nil && row.partIndex != nil {pipeline[id]=Pipeline()}
        guard ready,!serial.contains(id),let first=row.partIndex,
              let plan=plans[id] ?? (try? HLSPlan.read(row.folder,origin:row.source)),
              first>=0,first<plan.count else{return}
        plans[id]=plan
        // Bound out-of-order files on disk, without blocking the next missing part.
        let buffered=row.bufferedParts?.values.reduce(Int64(0),+) ?? 0
        guard buffered<96*1024*1024 else{return}
        // Submit a bounded batch before suspension. URLSession schedules the network work.
        let tune=pipeline[id,default:Pipeline()]
        // Queue work while foreground execution is still available. A slow
        // sample limits foreground concurrency, not the OS handoff horizon.
        // Keep explicit server backoff (serial) and the disk cap above.
        let depth=backgroundQueue ? 48:tune.limit
        for n in (first+1)..<min(first+Self.windowSize,plan.count) where ahead[id]?[n]==nil && row.bufferedParts?[n]==nil {
            // Reserve one slot for the first missing part.
            if (ahead[id]?.count ?? 0)>=depth-1 {break}
            let task=session.downloadTask(with:partRequest(row,plan,n))
            task.taskDescription=id.uuidString+":"+String(n)
            ahead[id,default:[:]][n]=task
            task.resume()
        }
    }
    private func received(_ row:Download)->Int64 {
        let buffered=row.bufferedParts?.values.reduce(Int64(0),+) ?? 0
        let pending=ahead[row.id]?.values.reduce(Int64(0)){$0+max(0,$1.countOfBytesReceived)} ?? 0
        return (row.savedBytes ?? 0)+buffered+pending+max(0,tasks[row.id]?.countOfBytesReceived ?? 0)
    }
    private func fillIdleSlots(_ id:UUID,_ head:URLSessionDownloadTask,_ before:Int64) {
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45) { [weak self,weak head] in
            guard let self,let head,self.tasks[id] === head,head.state == .running,
                  let i=self.index(id),self.jobs[i].phase == .active,!self.serial.contains(id),
                  let tune=self.pipeline[id],tune.hold==0,tune.limit<6,
                  self.ahead[id]?.count==tune.limit-1,self.received(self.jobs[i])==before,
                  let n=self.jobs[i].partIndex,let count=self.jobs[i].partCount,
                  count-n-(self.jobs[i].bufferedParts?.count ?? 0)>tune.limit else{return}
            self.pipeline[id]?.limit+=1
            self.prefetch(self.jobs[i])
            if self.pipeline[id]?.limit != 6 {self.fillIdleSlots(id,head,before)}
        }
    }
    private func watchHead(_ id:UUID,_ task:URLSessionDownloadTask,_ n:Int,_ baseline:Int,_ bytes:Int64){
        DispatchQueue.main.asyncAfter(deadline:.now()+2.5) { [weak self,weak task] in
            guard let self,let task,!self.backgroundQueue,self.tasks[id] === task,task.state == .running,
                  let i=self.index(id),self.jobs[i].partIndex==n,self.jobs[i].phase == .active,
                  !self.serial.contains(id),self.jobs[i].attempts==0 else{return}
            let now=task.countOfBytesReceived
            let peers=(self.jobs[i].bufferedParts?.count ?? 0)-baseline
            if now != bytes || peers<2 {
                self.watchHead(id,task,n,baseline,now)
                return
            }
            if let http=task.response as? HTTPURLResponse {
                guard [200,206].contains(http.statusCode) else{return}
            }
            // Keep large partial downloads. Retry a small stalled segment only once.
            guard now<=256*1024 else{return}
            self.tasks[id]=nil
            task.cancel()
            self.jobs[i].attempts+=1
            self.start(id)
        }
    }
    private func start(_ id:UUID, delay:Int=0) {
        guard let i=index(id),tasks[id]==nil,!stopping.contains(id) else{return}
        let row=jobs[i]
        let task:URLSessionDownloadTask
        if let n=row.partIndex {
            guard let plan=plans[id] ?? (try? HLSPlan.read(row.folder,origin:row.source)),n>=0,n<plan.count else{
                failure(i,"İndirme listesi okunamadı.",transient:false);return
            }
            plans[id]=plan
            task=ahead[id]?.removeValue(forKey:n) ?? session.downloadTask(with:partRequest(row,plan,n))
            let saved=row.savedBytes ?? 0
            let estimate=n>=2 ? saved*Int64(plan.count)/Int64(n):nil
            jobs[i].sample=TransferSample(bytes:received(row)+max(0,task.countOfBytesReceived),total:estimate,speed:delay>0 ? 0:row.sample.speed)
        } else if let data=try? Data(contentsOf:row.resumeFile), !data.isEmpty {
            task=session.downloadTask(withResumeData:data)
        } else {
            let target=row.fetchingAudio==true ? (row.audioURL ?? row.url):row.url
            var request=Resolver.request(target,source:row.source)
            if target==row.source,let root=Inbox.playerRoot(row.playerOrigin) {
                request.setValue(root,forHTTPHeaderField:"Referer")
                request.httpShouldHandleCookies=false
            }
            task=session.downloadTask(with:request)
            jobs[i].sample=TransferSample(bytes:0,total:nil,speed:0)
        }
        task.taskDescription=id.uuidString+(row.partIndex.map{":"+String($0)} ?? "")
        if delay>0 {task.earliestBeginDate=Date().addingTimeInterval(Double(delay))}
        jobs[i].phase=delay==0 ? .active:.retry
        jobs[i].note=delay==0 ? (row.partIndex==nil ? "":"Kelebek devraldı · Safari kapatılabilir"):"Ağ hatası · Yeniden deneme \(row.attempts)/\(Recovery.delays.count)"
        tasks[id]=task
        if row.partIndex==nil || meters[id]==nil {meters[id]=RateMeter()}
        let measured=meters[id,default:RateMeter()].update(jobs[i].sample.bytes,total:jobs[i].sample.total)
        if row.partIndex != nil && delay==0 {jobs[i].sample=measured}
        guard save() else{stopAhead(id);task.cancel();tasks[id]=nil;jobs[i].phase = .failed;finishTime(id,false);return}
        if task.state == .suspended {task.resume()}
        if delay==0 {
            prefetch(row)
            if let n=row.partIndex,row.attempts==0 {
                let baseline=row.bufferedParts?.count ?? 0
                if !serial.contains(id),pipeline[id]?.hold==0,(pipeline[id]?.limit ?? 6)<6 {
                    fillIdleSlots(id,task,received(jobs[i]))
                }
                watchHead(id,task,n,baseline,task.countOfBytesReceived)
            }
        }
        if UIApplication.shared.applicationState == .background {scheduleRefresh()}
        requestTime(id)
        report(id)
    }
    func pause(_ id:UUID) {
        if let i=index(id),let key=jobs[i].nativeID,jobs[i].phase == .active {
            native.running[key]?.suspend();jobs[i].phase = .paused;save();return
        }
        guard let i=index(id),let task=tasks.removeValue(forKey:id) else{return}
        finishTime(id,false)
        if jobs[i].partIndex != nil {
            stopAhead(id)
            jobs[i].phase = .paused;jobs[i].note="Tamamlanan parçalar korundu."
            task.cancel();save();return
        }
        stopping.insert(id)
        jobs[i].phase = .paused
        jobs[i].note="Durduruluyor…"
        save()
        task.cancel { data in
            DispatchQueue.main.async {
                self.stopping.remove(id)
                guard let i=self.index(id),self.jobs[i].phase == .paused else{return}
                self.record(data,id)
                self.jobs[i].note=self.fm.fileExists(atPath:self.jobs[i].resumeFile.path) ? "Kısmi dosya korundu.":"Sunucu devam bilgisi vermedi. Baştan indirilecek."
                self.save()
            }
        }
    }
    func resume(_ id:UUID) {
        guard let i=index(id),[.paused,.failed].contains(jobs[i].phase),!stopping.contains(id) else{return}
        if let key=jobs[i].nativeID {
            guard let task=native.running[key] else{jobs[i].phase = .active;fallback(i);return}
            jobs[i].phase = .active;save();task.resume();return
        }
        if let n=jobs[i].partIndex {
            clearLimits(id)
            jobs[i].attempts=0
            if n==jobs[i].partCount {jobs[i].phase = .checking;validate(id)}else{start(id)}
            return
        }
        guard jobs[i].vodDuration==nil else{warning="Safari’de oynatıcıdan yeniden aktarın.";return}
        jobs[i].attempts=0
        let row=jobs[i]
        if row.phase == .failed && row.note.contains("403") && SocialLink.site(row.source) == .youtube {
            jobs[i].phase = .retry
            jobs[i].note="Video bağlantısı yenileniyor…"
            Task { @MainActor in
                let options=try? await Resolver.resolve(row.source.absoluteString)
                guard let j=index(id),jobs[j].phase == .retry else{return}
                guard let pick=options?.first(where:{$0.height==row.height}) else {
                    failure(j,"HTTP 403 · YouTube bu kalite için erişilebilir adres vermedi.",transient:false)
                    return
                }
                row.cleanParts()
                record(nil,id)
                jobs[j].url=pick.url
                jobs[j].audioURL=pick.audioURL
                jobs[j].fetchingAudio=false
                start(id)
            }
            return
        }
        start(id)
    }
    func cancel(_ id:UUID) {
        guard let i=index(id),![.checking,.done].contains(jobs[i].phase) else{return}
        finishTime(id,false)
        if let key=jobs[i].nativeID {
            jobs[i].nativeID=nil
            native.stop(key)
            discardPackage(i)
        }
        jobs[i].phase = .cancelled;jobs[i].note=""
        jobs[i].cleanParts()
        plans[id]=nil;try? fm.removeItem(at:jobs[i].folder)
        stopAhead(id);clearLimits(id)
        tasks.removeValue(forKey:id)?.cancel()
        meters[id]=nil
        try? fm.removeItem(at:jobs[i].resumeFile)
        save()
    }
    func remove(_ id:UUID) {
        guard let i=index(id),[.done,.cancelled,.failed].contains(jobs[i].phase) else{return}
        let row=jobs[i]
        do {
            if let package=row.offlinePackage,fm.fileExists(atPath:package.path){try fm.removeItem(at:package)}
            try? fm.removeItem(at:row.folder)
            if fm.fileExists(atPath:row.file.path){try fm.removeItem(at:row.file)}
            try? fm.removeItem(at:row.resumeFile)
            clearLimits(id);plans[id]=nil;try? fm.removeItem(at:row.folder)
            jobs.remove(at:i);save()
        }catch{warning="Dosya silinemedi."}
    }
    private func record(_ data:Data?,_ id:UUID) {
        guard let i=index(id) else{return}
        if let data,!data.isEmpty {
            do{try data.write(to:jobs[i].resumeFile,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])}
            catch{warning="Devam bilgisi kaydedilemedi."}
        } else {try? fm.removeItem(at:jobs[i].resumeFile)}
    }
    private func current(_ task:URLSessionTask)->Int? {
        guard let id=jobID(task),let i=index(id),
              [.active,.retry].contains(jobs[i].phase), !stopping.contains(id) else{return nil}
        if let n=partNumber(task),let first=jobs[i].partIndex,n != first {
            guard n>first,n<min(first+Self.windowSize,jobs[i].partCount ?? 0),jobs[i].bufferedParts?[n]==nil else{return nil}
            if !ready && ahead[id]?[n]==nil {ahead[id,default:[:]][n]=task as? URLSessionDownloadTask}
            return ahead[id]?[n] === task ? i:nil
        }
        if !ready && tasks[id]==nil {tasks[id]=task as? URLSessionDownloadTask}
        guard tasks[id]===task else{return nil}
        return i
    }
    func urlSession(_ session:URLSession,downloadTask task:URLSessionDownloadTask,didWriteData bytesWritten:Int64,
                    totalBytesWritten bytes:Int64,totalBytesExpectedToWrite total:Int64) {
        guard let i=current(task) else{return}
        let id=jobs[i].id
        jobs[i].phase = .active
        defer {report(id)}
        if let n=jobs[i].partIndex,let count=jobs[i].partCount {
            let queue=backgroundQueue ? "planlanan istek":"etkin istek"
            jobs[i].note="Parça \(n+1)/\(count) · \(1+(ahead[id]?.count ?? 0)) \(queue) · Safari kapatılabilir"
            let saved=jobs[i].savedBytes ?? 0
            let estimate:Int64?=n>=2 ? saved*Int64(count)/Int64(n):nil
            jobs[i].sample=meters[id,default:RateMeter()].update(received(jobs[i]),total:estimate)
            return
        }
        jobs[i].note=jobs[i].audioURL==nil ? "" : (jobs[i].fetchingAudio==true ? "Ses · 2/2":"Görüntü · 1/2")
        jobs[i].sample=meters[id,default:RateMeter()].update(bytes,total:total)
        if lastSave.timeIntervalSinceNow < -1 {save()}
    }
    private func failure(_ i:Int,_ message:String,transient:Bool) {
        let id=jobs[i].id
        stopAhead(id)
        tasks[id]=nil;meters[id]=nil
        let count=jobs[i].attempts
        if transient && count<Recovery.delays.count {
            jobs[i].attempts+=1
            start(id,delay:Recovery.delays[count])
        } else {
            finishTime(id,false)
            jobs[i].phase = .failed;jobs[i].note=message;save()
        }
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
        guard let e=error as NSError?,let i=current(task) else{return}
        let id=jobs[i].id
        if let n=partNumber(task),n != jobs[i].partIndex {
            slowDown(jobs[i],temporary:e.domain==NSURLErrorDomain &&
                [NSURLErrorTimedOut,NSURLErrorNetworkConnectionLost,NSURLErrorNotConnectedToInternet,
                 NSURLErrorCannotConnectToHost,NSURLErrorDNSLookupFailed].contains(e.code))
            return
        }
        record(e.userInfo[NSURLSessionDownloadTaskResumeData] as? Data,id)
        let temporary=e.domain==NSURLErrorDomain && [NSURLErrorTimedOut,NSURLErrorNetworkConnectionLost,
            NSURLErrorNotConnectedToInternet,NSURLErrorCannotConnectToHost,NSURLErrorCannotFindHost,NSURLErrorDNSLookupFailed,
            NSURLErrorBadServerResponse].contains(e.code)
        failure(i,temporary ? "Bağlantı kesildi. Devam ettirmeyi deneyin.":"İndirme tamamlanamadı (\(e.code)).",transient:temporary)
    }
    func urlSession(_ session:URLSession,downloadTask task:URLSessionDownloadTask,didFinishDownloadingTo location:URL) {
        guard let i=current(task) else{return}
        let row=jobs[i]
        // A speculative failure never discards the current part. Retry in order.
        if let n=partNumber(task),n != row.partIndex {
            do {
                guard let http=task.response as? HTTPURLResponse else{throw Problem("HTTP")}
                let size=try storePart(row,n,http,location,task)
                ahead[row.id]?[n]=nil
                var buffered=row.bufferedParts ?? [:]
                buffered[n]=size
                jobs[i].bufferedParts=buffered
                let bytes=received(jobs[i])
                jobs[i].sample=meters[row.id,default:RateMeter()].update(bytes,total:row.sample.total)
                prefetch(jobs[i])
                report(row.id)
                save()
            } catch {
                let http=task.response as? HTTPURLResponse
                let transient=[408,500,502,503,504].contains(http?.statusCode ?? 0)
                slowDown(row,temporary:transient && http?.value(forHTTPHeaderField:"Retry-After")==nil)
            }
            return
        }
        guard let http=task.response as? HTTPURLResponse else{
            failure(i,"Medya yanıtı doğrulanamadı.",transient:false);return
        }
        tasks[row.id]=nil;if row.partIndex==nil {meters[row.id]=nil}
        guard [200,206].contains(http.statusCode) else {
            if row.partIndex != nil && http.statusCode==429 {slowDown(row,temporary:false)}
            if http.statusCode==403,SocialLink.site(row.source) == .youtube {
                failure(i,"YouTube erişimi reddetti (HTTP 403). Devam et ile bağlantıyı yenileyebilirsiniz.",transient:false)
                return
            }
            if http.statusCode==404 {
                let part=row.partIndex.map{"HLS parçası "+String($0+1)} ?? "Video dosyası"
                failure(i,part+" bulunamadı (HTTP 404). Safari’de sayfayı yenileyip asıl videoyu tekrar aktarın.",transient:false)
                return
            }
            failure(i,"Sunucu HTTP \(http.statusCode) döndürdü. Bağlantıyı kontrol edin.",transient:Recovery.retryable.contains(http.statusCode))
            return
        }
        do {
            if let n=row.partIndex,let count=row.partCount {
                let stored=try storePart(row,n,http,location,task)
                var saved=(row.savedBytes ?? 0)+stored
                var next=n+1
                while next<count,let expected=jobs[i].bufferedParts?.removeValue(forKey:next) {
                    let file=row.folder.appendingPathComponent("part-\(next)")
                    guard let actual=try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                          Int64(actual)==expected else{break}
                    saved+=expected;next+=1
                }
                jobs[i].savedBytes=saved
                jobs[i].partIndex=next;jobs[i].attempts=0
                if next<count {self.start(row.id);return}
                clearLimits(row.id);stopAhead(row.id)
                jobs[i].sample=TransferSample(bytes:saved,total:saved,speed:0)
                jobs[i].phase = .checking;meters[row.id]=nil;save();validate(row.id);return
            }
            let size=Int64(try location.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
            let headers=http.allHeaderFields.reduce(into:[String:String]()){$0[String(describing:$1.key).lowercased()]=String(describing:$1.value)}
            let start=http.statusCode==206 ? Int64(headers["content-range"]?.split(separator:" ").last?.split(separator:"-").first ?? "") ?? -1:0
            guard !(http.mimeType ?? "").hasPrefix("text/") else{throw Problem("Sunucu video göndermedi.")}
            guard Recovery.complete(status:http.statusCode,headers:headers,size:size,start:start) else{throw Problem("Dosya eksik.")}
            let target=row.audioURL==nil ? row.file : (row.fetchingAudio==true ? row.audioPart:row.videoPart)
            if fm.fileExists(atPath:target.path) {try fm.removeItem(at:target)}
            try fm.moveItem(at:location,to:target)
            if row.audioURL != nil && row.fetchingAudio != true {
                jobs[i].fetchingAudio=true
                record(nil,row.id)
                self.start(row.id)
                return
            }
            jobs[i].sample=TransferSample(bytes:size,total:size,speed:0)
            jobs[i].phase = .checking
            record(nil,row.id);save()
            validate(row.id)
        }catch{failure(i,(error as? Problem)?.message ?? "Video kaydedilemedi. Boş alanı kontrol edin.",transient:false)}
    }
    private func storePart(_ row:Download,_ n:Int,_ http:HTTPURLResponse,_ location:URL,_ task:URLSessionTask)throws->Int64 {
        let size=Int64(try location.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
        let headers=http.allHeaderFields.reduce(into:[String:String]()){$0[String(describing:$1.key).lowercased()]=String(describing:$1.value)}
        guard !(http.mimeType ?? "").hasPrefix("text/") else{throw Problem("Sunucu video göndermedi.")}
        let plan=try plans[row.id] ?? HLSPlan.read(row.folder,origin:row.source)
        guard plan.accepts(http,index:n,source:row.source,size:size),
              http.url==task.originalRequest?.url,
              (headers["content-length"].flatMap(Int64.init) ?? size)==size else{
            throw Problem("Parça boyutu veya sunucunun erişim izni doğrulanamadı.")
        }
        let dest=row.folder.appendingPathComponent("part-\(n)")
        if fm.fileExists(atPath:dest.path){try fm.removeItem(at:dest)}
        try fm.moveItem(at:location,to:dest)
        if !serial.contains(row.id) {pipeline[row.id,default:Pipeline()].completed(size)}
        return size
    }
    func continueChecks() {
        for job in jobs where job.phase == .checking && job.nativeID==nil {validate(job.id)}
    }
    private func releaseTime(_ id:UUID) {
        if let grant=timeGrants.removeValue(forKey:id),grant != .invalid {
            UIApplication.shared.endBackgroundTask(grant)
        }
    }
    private func validate(_ id:UUID) {
        guard let i=index(id),checking.insert(id).inserted else{return}
        let row=jobs[i]
        requestTime(id)
        report(id)
        // Claim time synchronously while the session still owns the completion event.
        // If iOS suspends us, the staged file remains private until the next validation.
        timeGrants[id]=UIApplication.shared.beginBackgroundTask(withName:"Kelebek video kontrolü") { [weak self] in
            guard let self else{return}
            if self.continuing[id] != nil {self.releaseTime(id);return}
            self.verificationTasks.removeValue(forKey:id)?.cancel()
            self.checking.remove(id)
            self.releaseTime(id)
            self.finishEvents()
        }
        verificationTasks[id]=Task { @MainActor in
            var merged=true
            if (row.audioURL != nil || row.vodDuration != nil) && !fm.fileExists(atPath:row.file.path) {
                jobs[i].note="Ses ve görüntü birleştiriliyor…"
                do {
                    if row.partIndex != nil {
                        let plan=try HLSPlan.read(row.folder,origin:row.source)
                        guard let script=Bundle.main.url(forResource:"native-ts",withExtension:"js") else{throw TSConverter.failure}
                        try await plan.assemble(folder:row.folder,outputs:[row.videoPart,row.audioPart],script:script)
                    }
                    try await Self.combine(row)
                } catch {merged=false}
            }
            let valid=merged ? await Self.verify(row):false
            guard !Task.isCancelled else{return}
            defer {
                verificationTasks[id]=nil
                checking.remove(id);finishEvents();releaseTime(id)
                if checking.isEmpty {endRefresh(true)}
            }
            guard let i=index(id),jobs[i].phase == .checking else{return}
            guard valid else {
                try? fm.removeItem(at:row.file)
                row.cleanParts()
                jobs[i].fetchingAudio=false
                failure(i,"Video eksik, korumalı veya oynatılamıyor.",transient:false);return
            }
            row.cleanParts()
            clearLimits(id);plans[id]=nil;try? fm.removeItem(at:row.folder)
            if let size=try? row.file.resourceValues(forKeys:[.fileSizeKey]).fileSize {
                jobs[i].sample=TransferSample(bytes:Int64(size),total:Int64(size),speed:0)
            }
            finishTime(id,true)
            jobs[i].phase = .done;jobs[i].completed=Date();jobs[i].note=""
            save()
            let c=UNMutableNotificationContent()
            c.title="İndirme tamamlandı";c.body=row.title;c.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:id.uuidString,content:c,trigger:nil))
        }
    }
    // Fragmented MP4s can report the movie duration plus the fragments.
    // Bound the composition to actual presentation samples, including reordered frames.
    static func measuredRange(_ asset:AVAsset,_ track:AVAssetTrack) throws ->CMTimeRange {
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:track,outputSettings:nil)
        output.alwaysCopiesSampleData=false
        let failure=Problem("Medya süresi doğrulanamadı.")
        guard reader.canAdd(output) else{throw failure}
        reader.add(output)
        guard reader.startReading() else{throw failure}
        var first=CMTime.positiveInfinity
        var last=CMTime.negativeInfinity
        while let sample=output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            if sample.numSamples==0 && sample.totalSampleSize==0 {continue}
            let pts=sample.presentationTimeStamp
            guard pts.isNumeric,sample.totalSampleSize>0 else{throw failure}
            let d=sample.duration
            first=min(first,pts)
            last=max(last,pts+(d.isNumeric && d > .zero ? d:.zero))
        }
        guard reader.status == .completed,first.isNumeric,last.isNumeric,last>first else{throw failure}
        return CMTimeRange(start:first,end:last)
    }

    static func combine(_ row:Download) async throws {
        let composition=AVMutableComposition()
        var duration:Double?
        for (url,type) in [(row.videoPart,AVMediaType.video),(row.audioURL==nil ? row.videoPart:row.audioPart,AVMediaType.audio)] {
            let asset=AVURLAsset(url:url)
            guard try await !asset.load(.hasProtectedContent),
                  let track=try await asset.loadTracks(withMediaType:type).first,
                  let output=composition.addMutableTrack(withMediaType:type,preferredTrackID:kCMPersistentTrackID_Invalid)
            else {throw Problem("Medya izi eksik.")}
            let range=try measuredRange(asset,track)
            if let expected=row.vodDuration,abs(expected-range.duration.seconds)>1 {throw Problem("Yayın süresi uyuşmuyor.")}
            if let duration,abs(duration-range.duration.seconds)>0.75 {throw Problem("Ses ve görüntü süreleri uyuşmuyor.")}
            duration=range.duration.seconds
            try output.insertTimeRange(range,of:track,at:.zero)
            if type == .video {output.preferredTransform=try await track.load(.preferredTransform)}
        }
        try? FileManager.default.removeItem(at:row.merged)
        guard let export=AVAssetExportSession(asset:composition,presetName:AVAssetExportPresetPassthrough)
        else {throw Problem("MP4 oluşturulamadı.")}
        export.outputURL=row.merged
        export.outputFileType = .mp4
        await withTaskCancellationHandler(operation:{await export.export()},onCancel:{export.cancelExport()})
        try Task.checkCancellation()
        guard export.status == .completed else {throw Problem("MP4 birleştirme başarısız.")}
        try FileManager.default.moveItem(at:row.merged,to:row.file)
    }

    static func verify(_ row:Download) async ->Bool {
        let asset=AVURLAsset(url:row.file)
        do {
            guard try await asset.load(.isPlayable),try await !asset.load(.hasProtectedContent),
                  let video=try await asset.loadTracks(withMediaType:.video).first else{return false}
            let seconds=try await asset.load(.duration).seconds
            guard seconds.isFinite,seconds>0 else{return false}
            let size=try await video.load(.naturalSize)
            guard size.width>0,size.height>0,row.height==0 || Int(size.height)==row.height else{return false}
            let tracks=[video]+Array(try await asset.loadTracks(withMediaType:.audio).prefix(1))
            if (row.audioURL != nil || SocialLink.site(row.source) == .youtube) && tracks.count<2 {return false}
            var range:(Double,Double)?
            for track in tracks {
                let reader=try AVAssetReader(asset:asset)
                let output=AVAssetReaderTrackOutput(track:track,outputSettings:nil)
                output.alwaysCopiesSampleData=false
                guard reader.canAdd(output) else{return false}
                reader.add(output)
                guard reader.startReading() else{return false}
                var first=Double.infinity,end=0.0
                while let sample=output.copyNextSampleBuffer() {
                    if Task.isCancelled {reader.cancelReading();return false}
                    // AVFoundation emits empty timing markers at edit boundaries.
                    // Only media samples count towards the required playable interval.
                    if sample.numSamples==0 && sample.totalSampleSize==0 {continue}
                    let t=sample.presentationTimeStamp.seconds
                    let d=sample.duration.seconds
                    guard t.isFinite,sample.totalSampleSize>0 else{return false}
                    first=min(t,first);end=max(end,t+(d.isFinite ? d:0))
                }
                guard reader.status == .completed, first.isFinite,end>first,abs(end-seconds)<0.8 else{return false}
                if let r=range,abs(first-r.0)>0.3 || abs(end-r.1)>0.75 {return false}
                range=(first,end)
            }
            return true
        }catch{return false}
    }

    func backgroundCompletion(_ identifier:String,_ callback:@escaping ()->Void) {
        if identifier==OfflineHLS.identifier {native.completion=callback;native.finishEvents();return}
        completion=callback
        if UIApplication.shared.applicationState == .background {backgroundQueue=true}
        finishEvents()
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session:URLSession){finishedEvents=true;finishEvents()}
    private func finishEvents(){
        guard ready,checking.isEmpty,finishedEvents,let callback=completion else{return}
        // Submit the next batch before returning execution time to iOS.
        if UIApplication.shared.applicationState == .background {enterBackground()}
        completion=nil;finishedEvents=false;callback()
    }
}

import JavaScriptCore

// Execute only the bundled converter. Media bytes never become JS source.
private final class TSConverter {
    let context:JSContext
    let function:JSValue
    static let failure=Problem("MPEG-TS parçası doğrulanamadı.")
    init(script:URL)throws {
        guard let ctx=JSContext() else{throw Self.failure}
        context=ctx
        ctx.evaluateScript(try String(contentsOf:script,encoding:.utf8))
        guard let fn=ctx.evaluateScript("createTS(true)"),ctx.exception==nil,!fn.isUndefined else{throw Self.failure}
        function=fn
    }
    func convert(_ data:Data)throws->Data {
        let ctx=context.jsGlobalContextRef
        guard let input=JSObjectMakeTypedArray(ctx,kJSTypedArrayTypeUint8Array,data.count,nil) else{throw Self.failure}
        JSValueProtect(ctx,input)
        defer {JSValueUnprotect(ctx,input)}
        guard let buffer=JSObjectGetTypedArrayBytesPtr(ctx,input,nil) else{throw Self.failure}
        data.copyBytes(to:buffer.assumingMemoryBound(to:UInt8.self),count:data.count)
        guard let arg=JSValue(jsValueRef:input,in:context),
              let result=function.call(withArguments:[arg]),context.exception==nil,result.isObject,
              let object=JSValueToObject(ctx,result.jsValueRef,nil) else{throw Self.failure}
        return try withExtendedLifetime(result){
            let length=JSObjectGetArrayBufferByteLength(ctx,object,nil)
            guard length>0,let ptr=JSObjectGetArrayBufferBytesPtr(ctx,object,nil) else{throw Self.failure}
            return Data(bytes:ptr,count:length)
        }
    }
}
extension HLSPlan {
    func assemble(folder:URL,outputs:[URL],script:URL)async throws {
        var number=0
        for (i,track) in tracks.enumerated(){
            let converter=track.ts ? try TSConverter(script:script):nil
            let out=outputs[i]
            guard FileManager.default.createFile(atPath:out.path,contents:nil) else{throw TSConverter.failure}
            let file=try FileHandle(forWritingTo:out)
            defer {try? file.close()}
            for _ in track.urls {
                try Task.checkCancellation()
                try autoreleasepool {
                    let bytes=try Data(contentsOf:folder.appendingPathComponent("part-\(number)"),options:.mappedIfSafe)
                    try file.write(contentsOf:converter?.convert(bytes) ?? bytes)
                }
                number+=1
            }
        }
    }
}

// The system owns the package and all network work. Never move a .movpkg.
private final class OfflineHLS:NSObject,AVAssetDownloadDelegate,@unchecked Sendable {
    static let identifier="tr.kelebek.indir.mobile.offline.v1"
    weak var owner:Transfers?
    var running=[UUID:AVAssetDownloadTask]()
    var completion:(()->Void)?
    var verifying=Set<UUID>()
    private var delivered=false
    private var timer:Timer?
    lazy var session:AVAssetDownloadURLSession = {
        let config=URLSessionConfiguration.background(withIdentifier:Self.identifier)
        config.sessionSendsLaunchEvents=true
        config.isDiscretionary=false
        config.httpCookieStorage=nil
        config.httpShouldSetCookies=false
        config.urlCredentialStorage=nil
        return AVAssetDownloadURLSession(configuration:config,assetDownloadDelegate:self,delegateQueue:.main)
    }()
    func restore(_ done:@escaping ()->Void){
        session.getAllTasks { list in
            DispatchQueue.main.async {
                for case let task as AVAssetDownloadTask in list where task.state != .completed && task.state != .canceling {
                    guard let key=UUID(uuidString:task.taskDescription ?? ""),
                          let row=self.owner?.jobs.first(where:{$0.nativeID==key}),
                          row.phase == .active || row.phase == .paused,
                          self.running[key]==nil else{task.cancel();continue}
                    self.track(key,task)
                    if row.phase == .active && task.state == .suspended {task.resume()}
                    if row.phase == .paused && task.state == .running {task.suspend()}
                }
                done()
            }
        }
    }
    func track(_ key:UUID,_ task:AVAssetDownloadTask){
        running[key]=task
        if timer==nil {
            timer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in self?.sample()}
        }
    }
    func sample(){
        for (key,task) in running where task.state == .running {
            owner?.nativeProgress(key,task.progress.fractionCompleted,task.countOfBytesReceived)
        }
    }
    func stop(_ key:UUID){
        let task=running.removeValue(forKey:key)
        if task?.state != .completed {task?.cancel()}
        if running.isEmpty {timer?.invalidate();timer=nil}
    }
    func urlSession(_ session:URLSession,assetDownloadTask task:AVAssetDownloadTask,willDownloadTo location:URL){
        owner?.nativeLocation(task,location)
    }
    func urlSession(_ session:URLSession,assetDownloadTask task:AVAssetDownloadTask,didFinishDownloadingTo location:URL){
        owner?.nativeLocation(task,location)
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?){
        guard let key=UUID(uuidString:task.taskDescription ?? "") else{return}
        stop(key)
        owner?.nativeFinished(key,error)
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session:URLSession){delivered=true;finishEvents()}
    func finishEvents(){
        guard delivered,owner?.ready==true,verifying.isEmpty,let callback=completion else{return}
        completion=nil;delivered=false;callback()
    }
}

extension Transfers {
    private func startNative(_ row:Download,_ plan:HLSPlan)->Bool {
        guard let i=index(row.id),let track=plan.tracks.first,let url=track.playlist,
              url.scheme=="https",row.height>0 || plan.tracks.count==1 else{return false}
        // A separate rendition must be selected explicitly; keep the original
        // exact-track downloader when the master lacks a language tag.
        if plan.tracks.count>1 && (track.language ?? "").isEmpty {return false}
        let key=UUID()
        jobs[i].nativeID=key
        jobs[i].nativeFraction=0
        jobs[i].note="iOS çevrimdışı indirme hazırlanıyor"
        guard save() else{jobs[i].nativeID=nil;jobs[i].nativeFraction=nil;return false}
        Task { @MainActor in
            let asset=AVURLAsset(url:url,options:[AVURLAssetHTTPCookiesKey:[HTTPCookie]()])
            let config=AVAssetDownloadConfiguration(asset:asset,title:row.title)
            if row.height>0 {
                let predicate=AVAssetVariantQualifier.predicate(forPresentationHeight:CGFloat(row.height),operatorType:.equalTo)
                config.primaryContentConfiguration.variantQualifiers=[AVAssetVariantQualifier(predicate:predicate)]
            }
            if let language=track.language {
                let group=try? await asset.loadMediaSelectionGroup(for:.audible)
                guard let group,let selection=(try? await asset.load(.preferredMediaSelection))?.mutableCopy() as? AVMutableMediaSelection,
                      let option=group.options.first(where:{$0.extendedLanguageTag?.lowercased()==language.lowercased()}) else{
                    if let j=index(row.id),jobs[j].nativeID==key,jobs[j].phase == .active {fallback(j)}
                    return
                }
                selection.select(option,in:group)
                config.primaryContentConfiguration.mediaSelections=[selection]
            }
            guard let j=index(row.id),jobs[j].nativeID==key,jobs[j].phase == .active else{return}
            let task=native.session.makeAssetDownloadTask(downloadConfiguration:config)
            task.taskDescription=key.uuidString
            native.track(key,task)
            jobs[j].note="iOS çevrimdışı indirme · Safari kapatılabilir"
            save();task.resume()
        }
        return true
    }
    fileprivate func nativeLocation(_ task:AVAssetDownloadTask,_ location:URL){
        guard let key=UUID(uuidString:task.taskDescription ?? ""),let i=jobs.firstIndex(where:{$0.nativeID==key}),
              location.isFileURL,location.pathExtension=="movpkg" else{return}
        let home=URL(fileURLWithPath:NSHomeDirectory()).resolvingSymlinksInPath().path+"/"
        let path=location.resolvingSymlinksInPath().path
        guard path.hasPrefix(home) else{return}
        jobs[i].packagePath=String(path.dropFirst(home.count));save()
    }
    fileprivate func nativeProgress(_ key:UUID,_ fraction:Double,_ bytes:Int64){
        guard let i=jobs.firstIndex(where:{$0.nativeID==key}),jobs[i].phase == .active,fraction.isFinite else{return}
        let f=max(jobs[i].nativeFraction ?? 0,min(0.999,fraction))
        let amount=max(jobs[i].sample.bytes,bytes)
        let total=f>0.001 && amount>0 ? Int64(min(1e18,Double(amount)/f)):nil
        jobs[i].nativeFraction=f
        let id=jobs[i].id
        jobs[i].sample=meters[id,default:RateMeter()].update(amount,total:total)
        if Date().timeIntervalSince(lastSave)>5 {save()}
    }
    private func discardPackage(_ i:Int){
        if let url=jobs[i].offlinePackage {try? fm.removeItem(at:url)}
        jobs[i].packagePath=nil;jobs[i].nativeFraction=nil
    }
    private func fallback(_ i:Int){
        let id=jobs[i].id
        if let key=jobs[i].nativeID {native.stop(key)}
        discardPackage(i);jobs[i].nativeID=nil;meters[id]=nil
        jobs[i].sample=TransferSample(bytes:0,total:nil,speed:0)
        if jobs[i].phase == .paused {save();return}
        start(id)
    }
    fileprivate func nativeFinished(_ key:UUID,_ error:Error?){
        guard let i=jobs.firstIndex(where:{$0.nativeID==key}),!native.verifying.contains(key) else{return}
        let row=jobs[i]
        guard error==nil,let url=row.offlinePackage else{fallback(i);return}
        native.verifying.insert(key);jobs[i].phase = .checking;save()
        Task { @MainActor in
            defer {native.verifying.remove(key);native.finishEvents()}
            let asset=AVURLAsset(url:url)
            do {
                let plan=try HLSPlan.read(row.folder,origin:row.source)
                guard asset.assetCache?.isPlayableOffline==true,try await asset.load(.isPlayable),
                      try await !asset.load(.hasProtectedContent),
                      let video=try await asset.loadTracks(withMediaType:.video).first,
                      let expected=row.vodDuration,expected>0,
                      abs(try await asset.load(.duration).seconds-expected)<3,
                      let size=try? await video.load(.naturalSize),size.height>0,
                      row.height==0 || Int(size.height)==row.height else{throw Problem("Eksik HLS")}
                if row.audioURL != nil || plan.tracks.first?.expectsAudio==true {
                    guard try await !asset.loadTracks(withMediaType:.audio).isEmpty else{throw Problem("Ses eksik")}
                }
                let bytes=await Task.detached {
                    let files=FileManager.default.enumerator(at:url,includingPropertiesForKeys:[.fileSizeKey])
                    var sum:Int64=0
                    while let file=files?.nextObject() as? URL {
                        sum+=Int64((try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
                    }
                    return sum
                }.value
                guard bytes>0,let j=index(row.id),jobs[j].nativeID==key else{throw Problem("Paket eksik")}
                jobs[j].phase = .done;jobs[j].completed=Date();jobs[j].nativeID=nil
                jobs[j].nativeFraction=1;jobs[j].note="";meters[row.id]=nil
                jobs[j].sample=TransferSample(bytes:bytes,total:bytes,speed:0)
                save()
                let c=UNMutableNotificationContent()
                c.title="İndirme tamamlandı";c.body=row.title;c.sound = .default
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:row.id.uuidString,content:c,trigger:nil))
            } catch {
                if let j=index(row.id),jobs[j].nativeID==key {fallback(j)}
            }
        }
    }
    func makeMP4(_ id:UUID){
        guard let i=index(id),jobs[i].phase == .done,jobs[i].offlinePackage != nil else{return}
        var row=jobs[i]
        guard !jobs.contains(where:{$0.url==row.url && ![.done,.cancelled].contains($0.phase)}) else{warning="Bu indirme zaten listede.";return}
        let old=row.folder
        row.id=UUID();row.packagePath=nil;row.nativeFraction=nil;row.completed=nil;row.phase = .active
        row.title+=" · MP4";row.sample=TransferSample(bytes:0,total:nil,speed:0)
        do {
            try fm.copyItem(at:old,to:row.folder)
            jobs.insert(row,at:0)
            guard save() else{jobs.removeFirst();try? fm.removeItem(at:row.folder);return}
            start(row.id)
        } catch {warning="MP4 için Safari’den yeniden aktarın."}
    }
}
