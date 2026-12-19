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

// Only the authenticated begin reply carries this per-transfer capability.
// The port is loopback-only. This endpoint accepts data blocks, never commands.
final class SafariBlockStream {
    private let listener:NWListener
    private let queue=DispatchQueue(label:"tr.kelebek.safari.blocks")
    private let key=SymmetricKey(size:.bits256)
    private let job:UUID
    private var peer:NWConnection?
    private var stopped=false

    init(job:UUID) throws {
        self.job=job
        let parameters=NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any)
        let ws=NWProtocolWebSocket.Options()
        ws.autoReplyPing=true
        ws.maximumMessageSize=65536+64
        parameters.defaultProtocolStack.applicationProtocols.insert(ws,at:0)
        listener=try NWListener(using:parameters)
    }

    func start() -> [String:Any]? {
        let ready=DispatchSemaphore(value:0)
        listener.stateUpdateHandler={ state in
            switch state {
            case .ready,.failed:ready.signal()
            default:break
            }
        }
        listener.newConnectionHandler={ [weak self] connection in
            guard let self,!self.stopped,self.peer==nil else{connection.cancel();return}
            self.peer=connection
            connection.stateUpdateHandler={ [weak self,weak connection] state in
                guard let self,self.peer===connection else{return}
                switch state {
                case .cancelled,.failed:self.peer=nil
                default:break
                }
            }
            connection.start(queue:self.queue)
            self.receive(connection)
        }
        listener.start(queue:queue)
        guard ready.wait(timeout:.now()+2) == .success,let port=listener.port else{
            stop()
            return nil
        }
        return ["port":Int(port.rawValue),"key":key.withUnsafeBytes{Data($0).base64EncodedString()}]
    }

    func stop() {
        queue.async {
            self.stopped=true
            self.listener.cancel()
            self.peer?.cancel()
            self.peer=nil
        }
    }

    private func receive(_ connection:NWConnection) {
        connection.receiveMessage { [weak self] bytes,_,complete,error in
            guard let self,!self.stopped,self.peer===connection,error==nil,complete,let bytes,
                  let box=try? AES.GCM.SealedBox(combined:bytes),
                  let block=try? AES.GCM.open(box,using:self.key,authenticating:Data([1])),
                  (6...65541).contains(block.count) else{connection.cancel();return}
            let index=block.prefix(4).reduce(0){($0<<8)|Int($1)}
            let message:[String:Any]=["action":"browser-hls-chunk","jobId":self.job.uuidString,
                "index":index,"track":Int(block[4]),"bytes":Data(block.dropFirst(5))]
            var reply:[String:Any]
            do {
                reply=try handle(message,wake:false)
            } catch {
                reply=["reason":(error as? Problem)?.reason ?? "storage",
                       "error":(error as? Problem)?.message ?? "Safari bloğu diske yazılamadı."]
            }
            reply["index"]=index
            guard let json=try? JSONSerialization.data(withJSONObject:reply),
                  let sealed=try? AES.GCM.seal(json,using:self.key,authenticating:Data([2])).combined
            else{connection.cancel();return}
            let meta=NWProtocolWebSocket.Metadata(opcode:.binary)
            let context=NWConnection.ContentContext(identifier:"ack",metadata:[meta])
            connection.send(content:sealed,contentContext:context,isComplete:true,completion:.contentProcessed { [weak self] error in
                guard error==nil,let self,!self.stopped else{connection.cancel();return}
                self.receive(connection)
            })
        }
    }
}
