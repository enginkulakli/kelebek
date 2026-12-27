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
        self.wfile.write(body)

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
            precondition(row.sample.speed>0)
        }
        return true
    }
    func finishTime(_ id:UUID,_ success:Bool){}
    func failure(_ i:Int,_ message:String,transient:Bool){fatalError(message)}
    var started=Date()
    var mode=""
    func run(_ name:String){
        mode=name
        let base=URL(string:"http://127.0.0.1:"+CommandLine.arguments[2]+"/"+name+"/")!
        let urls=(0..<18).map{base.appendingPathComponent(String($0))}
        let row=Download(source:base,url:urls[0],partIndex:0,partCount:18,savedBytes:0,quality:"",height:0,title:"")
        var probe=row
        probe.partIndex=7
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
    }
    func validate(_ id:UUID){
        precondition(jobs[0].savedBytes==18*65536)
        for n in 0..<18 {
            let data=try! Data(contentsOf:jobs[0].folder.appendingPathComponent("part-"+String(n)))
            precondition(data==Data(repeating:UInt8(n),count:65536))
        }
        print(mode,Date().timeIntervalSince(started))
        if mode=="reject"{exit(0)}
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
    server.temporary=False
    server.rejected=False
    Thread(target=server.serve_forever,daemon=True).start()
    file=Path(path)/'main.swift'
    file.write_text(swift)
    subprocess.run(['xcrun','swiftc','-module-cache-path','build/expiration-cache','shared/TransferCore.swift',str(file),'-o',path+'/test'],check=True)
    subprocess.run([path+'/test',path,str(server.server_port)],check=True,timeout=25)
    assert server.rejected and server.temporary
    server.shutdown()
