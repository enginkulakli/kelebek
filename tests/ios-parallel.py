"""Run the iOS HLS scheduler against delayed loopback segments on macOS."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
import subprocess,tempfile,time

class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def do_GET(self):
        case,number=self.path.strip('/').split('/')
        n=int(number)
        if case=='background' and n==0:
            self.server.background_heads+=1
            time.sleep(3)
        elif case=='idle':
            self.server.idle.append(time.monotonic())
            time.sleep(1.8 if n<6 else .08)
        elif case=='stall':
            self.server.starts.append(time.monotonic())
            if n==0:
                self.server.first+=1
            time.sleep(10 if n==0 and self.server.first==1 else .2)
        else:
            time.sleep(.12 if n%3==0 else .06)
        if case=='temporary' and n==1 and not self.server.temporary:
            self.server.temporary=True
            self.send_error(503)
            return
        if case=='reject'  and n==1 and not self.server.rejected:
            self.server.rejected=True
            self.send_error(429)
            return
        body=bytes([n])*65536
        self.send_response(200)
        self.send_header("Content-Type","video/mp2t")
        self.send_header('Content-Length',str(len(body)))
        self.end_headers()
        try:
            if case=='partial' and n==0:
                self.server.partial+=1
                if self.server.partial==1:
                    self.wfile.write(body[:4096])
                    time.sleep(5)
                    self.wfile.write(body[4096:])
                    return
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            assert (case in ('stall','partial') and n==0) or (case in ('temporary','reject') and n==2), (case,n)

s=Path('ios/Transfers.swift').read_text()
def section(a,b):
    start=s.index(a)
    return s[start:s.index(b,start)]
plan=Path('ios/Inbox.swift').read_text().split('struct HLSPlan:Codable')[1].split('\n}')[0]
swift='''
import Foundation
enum Inbox {static func playerRoot(_ s:String?)->String?{nil}}
enum Resolver {static func request(_ u:URL,source:URL)->URLRequest{URLRequest(url:u)}}
struct HLSPlan:Codable'''+plan+'''
}
'''+section('enum Phase:', 'final class Transfers')+'''
final class Transfers:NSObject,URLSessionDownloadDelegate,@unchecked Sendable {
    static let root=URL(fileURLWithPath:CommandLine.arguments[1])
    let fm=FileManager.default
    var jobs=[Download]()
    let ready=true
'''+section('    private var plans=', '    private var checking=')+'''
    var stopping=Set<UUID>()
    lazy var session=URLSession(configuration:.ephemeral,delegate:self,delegateQueue:.main)
    func index(_ id:UUID)->Int?{0}
    @discardableResult func save()->Bool{
        if let row=jobs.first,let first=row.partIndex,first>4 && first<12 {
            if mode=="temporary" {precondition(!serial.contains(row.id))}
            if mode=="reject" {precondition(serial.contains(row.id))}
            if mode != "stall" && mode != "partial" && mode != "background" {precondition(row.sample.speed>0)}
        }
        return true
    }
    func report(_ id:UUID){}
    func finishTime(_ id:UUID,_ success:Bool){}
    func failure(_ i:Int,_ message:String,transient:Bool){fatalError(message)}
    var started=Date()
    var mode=""
    func run(_ name:String){
        var tuning=Pipeline(began:0)
        for second in 1...6 {
            for _ in 0..<tuning.limit {tuning.completed(1000,now:Double(second))}
        }
        precondition(tuning.limit==6)
        for _ in 0..<6 {tuning.completed(100,now:7)}
        precondition(tuning.limit==5)
        backgroundQueue=false
        mode=name
        let base=URL(string:"http://127.0.0.1:"+CommandLine.arguments[2]+"/"+name+"/")!
        let count=name=="stall" ? 100:(name=="background" ? 64:18)
        let urls=(0..<count).map{base.appendingPathComponent(String($0))}
        let row=Download(source:base,url:urls[0],partIndex:0,partCount:count,savedBytes:0,quality:"",height:0,title:"")
        var probe=row
        probe.partIndex=count/2-2
        probe.bufferedParts=[8:65536,9:65536]
        precondition(probe.activityLabel=="%50 · Video indiriliyor")
        probe.phase = .checking
        precondition(probe.activityLabel=="Video doğrulanıyor")
        jobs=[row]
        try! fm.createDirectory(at:row.folder,withIntermediateDirectories:true)
        plans[row.id]=HLSPlan(tracks:[.init(ts:true,urls:urls,ranges:nil)])
        if name=="serial"{serial.insert(row.id)}
        started=Date()
        start(row.id)
        if mode=="background" {
            backgroundQueue=true
            pipeline[row.id]=Pipeline(limit:2,hold:2)
            prefetch(row)
            precondition(ahead[row.id]?.count==47)

        }
    }
    func validate(_ id:UUID){
        let count=jobs[0].partCount!
        precondition(jobs[0].savedBytes==Int64(count*65536))
        for n in 0..<count {
            let data=try! Data(contentsOf:jobs[0].folder.appendingPathComponent("part-"+String(n)))
            precondition(data==Data(repeating:UInt8(n),count:65536))
        }
        print(mode,Date().timeIntervalSince(started))
        if mode=="stall"{run("partial");return}
        if mode=="partial"{run("background");return}
        if mode=="background"{exit(0)}
        if mode=="reject"{run("idle");return}
        if mode=="idle"{run("stall");return}
        run(mode=="serial" ? "parallel":mode=="parallel" ? "temporary":"reject")
    }
'''+section('    private func jobID(', '        if UIApplication.shared.applicationState == .background {scheduleRefresh()}')+'''
    }
'''+section('    private func current(', '    func urlSession(_ session:URLSession,downloadTask task:URLSessionDownloadTask,didWriteData')+section('    func urlSession(_ session:URLSession,downloadTask task:URLSessionDownloadTask,didFinishDownloadingTo','            let size=Int64(try location.resourceValues')+'''
        }catch{fatalError(String(describing:error))}
    }
'''+section('    private func storePart(', '    func continueChecks()')+'''
}
let engine=Transfers()
engine.run("serial")
dispatchMain()
'''
with tempfile.TemporaryDirectory() as path,ThreadingHTTPServer(('127.0.0.1',0),Handler) as server:
    server.idle=[]
    server.background_heads=0
    server.partial=0
    server.first=0
    server.starts=[]
    server.temporary=False
    server.rejected=False
    Thread(target=server.serve_forever,daemon=True).start()
    file=Path(path)/'main.swift'
    file.write_text(swift)
    subprocess.run(['xcrun','swiftc','-module-cache-path','build/expiration-cache','shared/TransferCore.swift',str(file),'-o',path+'/test'],check=True)
    subprocess.run([path+'/test',path,str(server.server_port)],check=True,timeout=40)
    assert server.background_heads==1
    assert server.partial==2
    assert server.rejected and server.temporary
    gap=max(b-a for a,b in zip(server.starts,server.starts[1:]))
    print("max request gap",round(gap,3))
    assert gap<2 and server.first==2
    assert server.starts[1]-server.starts[0]<1
    assert server.idle[5]-server.idle[0]<1.8
    print("six pending requests after", round(server.idle[5]-server.idle[0],3))
    server.shutdown()
