import Foundation
func extID() throws -> String {try String(contentsOf:resources.appendingPathComponent("extension-id.txt"),encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)}
func register() throws {
    let origin="chrome-extension://"+(try extID())+"/"
    let manifest:[String:Any]=["name":"tr.kelebek.indir","description":"Kelebek","path":Bundle.main.executableURL!.path,"type":"stdio","allowed_origins":[origin]]
    for browser in ["Google/Chrome","Microsoft Edge"]{
        let dir=support.deletingLastPathComponent().appendingPathComponent(browser+"/NativeMessagingHosts")
        try mkdir(dir)
        try JSONSerialization.data(withJSONObject:manifest).write(to:dir.appendingPathComponent("tr.kelebek.indir.json"),options:.atomic)
    }
}
func exact(_ n:Int)->Data? {
    var d=Data()
    while d.count<n {let part=FileHandle.standardInput.readData(ofLength:n-d.count);if part.isEmpty{return nil};d.append(part)}
    return d
}
func handle(_ m:[String:Any],wake:Bool=true)throws -> [String:Any] {
    let u=try checked(m["url"] as? String ?? "")
    switch m["action"] as? String {
    case "probe":
        let info=try probe(u)
        return ["title":info.title,"formats":info.formats.map{["id":$0.id,"label":$0.label]}]
    case "enqueue":
        let f=m["format"] as? String ?? ""
        guard validID(f) else{throw Problem("Geçersiz format.")}
        let job=Job(url:u.absoluteString,format:f,quality:String((m["quality"] as? String ?? f).prefix(150)),title:String((m["title"] as? String ?? u.lastPathComponent).prefix(200)))
        try mkdir(inbox)
        let file=inbox.appendingPathComponent(job.id.uuidString+".json")
        try JSONEncoder().encode(job).write(to:file,options:.atomic)
        if wake{_=try run("/usr/bin/open",["-g",Bundle.main.bundleURL.path])}
        return ["ok":true]
    default:throw Problem("Bilinmeyen işlem.")
    }
}
func nativeHost() {
    guard let h=exact(4) else{return}
    let n=h.enumerated().reduce(0){$0 | (Int($1.element)<<($1.offset*8))}
    guard n>0,n<=65536,let d=exact(n) else{return}
    let r:[String:Any]
    do {r=try handle((try JSONSerialization.jsonObject(with:d) as? [String:Any]) ?? [:])}
    catch {r=["error":(error as? Problem)?.message ?? "İstek tamamlanamadı."]}
    guard let data=try? JSONSerialization.data(withJSONObject:r) else{return}
    var size=UInt32(data.count).littleEndian
    FileHandle.standardOutput.write(Data(bytes:&size,count:4));FileHandle.standardOutput.write(data)
}
