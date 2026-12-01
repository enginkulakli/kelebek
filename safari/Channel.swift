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
        let fail=["error":"Kelebek’i açın ve Safari eşleştirme kodunu kontrol edin."]
        guard let data=Data(base64Encoded:secret),data.count==32,let json=try? JSONSerialization.data(withJSONObject:body) else {done(fail);return}
        let key=SymmetricKey(data:data),id=UUID()
        guard let frame=try? pack(Envelope(id:id,time:Date(),json:json),key:key) else{done(fail);return}
        let conn=NWConnection(host:"127.0.0.1",port:port,using:.tcp)
        let queue=DispatchQueue(label:"tr.kelebek.safari.request")
        var finished=false
        func finish(_ reply:[String:Any]){
            guard !finished else{return};finished=true;conn.stateUpdateHandler=nil;conn.cancel();done(reply)
        }
        conn.stateUpdateHandler={ state in
            switch state {
            case .ready:
                conn.send(content:frame,completion:.contentProcessed{error in
                    if error != nil {finish(fail);return}
                    read(conn,key:key){result in
                        guard let packet=try? result.get(),packet.id==id,
                              let reply=(try? JSONSerialization.jsonObject(with:packet.json)) as? [String:Any] else {finish(fail);return}
                        finish(reply)
                    }
                })
            case .failed,.waiting: finish(fail)
            default: break
            }
        }
        conn.start(queue:queue)
        queue.asyncAfter(deadline:.now()+270){finish(fail)}
    }
}
