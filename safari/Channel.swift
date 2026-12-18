import Foundation
import CryptoKit
import Network

enum LinkError: Error { case invalid, offline }
struct Envelope: Codable {
    let id: UUID
    let time: Date
    let json: Data
}
enum SafariChannel {
    static let port = NWEndpoint.Port(rawValue: 49736)!
    static func pack(_ item: Envelope, key: SymmetricKey) throws -> Data {
        let box = try ChaChaPoly.seal(JSONEncoder().encode(item), using: key).combined
        guard box.count < 1024*1024 else { throw LinkError.invalid }
        var length = UInt32(box.count).bigEndian
        return Data(bytes: &length, count: 4) + box
    }
    static func read(_ conn: NWConnection, key: SymmetricKey, completion: @escaping (Result<Envelope,Error>)->Void) {
        conn.receive(minimumIncompleteLength:4,maximumLength:4) { head,_,_,_ in
            guard let head=head,head.count==4 else { completion(.failure(LinkError.offline)); return }
            let n=head.reduce(0){($0<<8)|Int($1)}
            guard (1..<1024*1024).contains(n) else {completion(.failure(LinkError.invalid));return}
            conn.receive(minimumIncompleteLength:n,maximumLength:n){bytes,_,_,_ in
                completion(Result {
                    guard let bytes=bytes, bytes.count==n else {throw LinkError.offline}
                    let plain=try ChaChaPoly.open(ChaChaPoly.SealedBox(combined:bytes),using:key)
                    return try JSONDecoder().decode(Envelope.self,from:plain)
                })
            }
        }
    }
    static func request(_ body:[String:Any],secret:String,done:@escaping([String:Any])->Void) {
        func failure(_ reason:String)->[String:Any] {
            ["error":"Kelebek ile yerel bağlantı tamamlanamadı. Uygulamanın açık olduğunu kontrol edin.",
             "reason":reason]
        }
        guard let data=Data(base64Encoded:secret),data.count==32 else {
            done(["error":"Safari eşleştirme kodu geçersiz.","reason":"pairing"]);return
        }
        guard let json=try? JSONSerialization.data(withJSONObject:body) else {done(failure("encode"));return}
        let key=SymmetricKey(data:data),id=UUID()
        guard let frame=try? pack(Envelope(id:id,time:Date(),json:json),key:key) else{done(failure("pack"));return}
        let conn=NWConnection(host:"127.0.0.1",port:port,using:.tcp)
        let queue=DispatchQueue(label:"tr.kelebek.safari.request")
        let timeout=DispatchSource.makeTimerSource(queue:queue)
        var finished=false
        func finish(_ reply:[String:Any]){
            guard !finished else{return}
            finished=true
            timeout.cancel()
            conn.stateUpdateHandler=nil
            conn.cancel()
            done(reply)
        }
        conn.stateUpdateHandler={ state in
            switch state {
            case .ready:
                conn.send(content:frame,completion:.contentProcessed{error in
                    if error != nil {finish(failure("send"));return}
                    read(conn,key:key){result in
                        let packet:Envelope
                        switch result {
                        case .success(let value):packet=value
                        case .failure(LinkError.offline):finish(failure("read"));return
                        case .failure:finish(failure("invalid-response"));return
                        }
                        guard packet.id==id,
                              let reply=(try? JSONSerialization.jsonObject(with:packet.json)) as? [String:Any] else {finish(failure("invalid-response"));return}
                        finish(reply)
                    }
                })
            case .failed: finish(failure("connect"))
            case .waiting: finish(failure("waiting"))
            default: break
            }
        }
        let isTransfer=(body["action"] as? String)?.hasPrefix("browser-hls-") == true
        timeout.schedule(deadline:.now() + (isTransfer ? 15 : 270))
        timeout.setEventHandler {finish(failure("timeout"))}
        timeout.resume()
        conn.start(queue:queue)
    }
}
