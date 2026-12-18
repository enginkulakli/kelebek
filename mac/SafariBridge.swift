import Foundation
import CryptoKit
import Network
final class SafariBridge {
    let listener:NWListener
    let queue=DispatchQueue(label:"tr.kelebek.safari.listener")
    let key:SymmetricKey
    private var seen=[UUID:Date]()
    private var clients=0
    init(secret:String)throws {
        guard let bytes=Data(base64Encoded:secret),bytes.count==32 else{throw LinkError.invalid}
        key=SymmetricKey(data:bytes)
        let params=NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:SafariChannel.port)
        listener=try NWListener(using:params)
    }
    func start(ready:@escaping()->Void,failed:@escaping(Error)->Void){
        listener.stateUpdateHandler={ [weak self] state in
            switch state {
            case .ready:DispatchQueue.main.async{ready()}
            case .failed(let error):self?.listener.cancel();DispatchQueue.main.async{failed(error)}
            default:break
            }
        }
        listener.newConnectionHandler={ [weak self] conn in self?.accept(conn) }
        listener.start(queue:queue)
    }
    private func accept(_ c:NWConnection){
        guard clients<8 else{c.cancel();return}
        clients+=1
        c.stateUpdateHandler={ [weak self] state in if case .cancelled=state{self?.clients-=1;c.stateUpdateHandler=nil} }
        c.start(queue:queue)
        var received=false
        queue.asyncAfter(deadline:.now()+8){if !received{c.cancel()}}
        SafariChannel.read(c,key:key){result in
            received=true
            guard let packet=try? result.get(),abs(packet.time.timeIntervalSinceNow)<60,
                  let body=(try? JSONSerialization.jsonObject(with:packet.json)) as? [String:Any] else{c.cancel();return}
            self.seen=self.seen.filter{$0.value.timeIntervalSinceNow > -125}
            guard self.seen.updateValue(Date(),forKey:packet.id)==nil else{c.cancel();return}
            DispatchQueue.global(qos:.userInitiated).async {
                let reply:[String:Any]
                do {reply=try handle(body,wake:false)} catch {
                    logFailure("Safari isteği",error)
                    let message=(error as? Problem)?.message ?? "Safari isteği işlenemedi."
                    let reason=(error as? Problem)?.reason ?? (error is CocoaError ? "storage" : "unknown")
                    reply=["error":message,"reason":reason,"protected":message.contains(" DRM ")]
                }
                guard let data=try? JSONSerialization.data(withJSONObject:reply),
                      let frame=try? SafariChannel.pack(Envelope(id:packet.id,time:Date(),json:data),key:self.key) else{c.cancel();return}
                c.send(content:frame,completion:.contentProcessed{_ in c.cancel()})
            }
        }
    }
}
