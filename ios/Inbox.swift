import Foundation
import CryptoKit

// One atomic file per distinct link. Only the app consumes these files.
enum Inbox {
    static let group = "group.tr.kelebek.indir.mobile"
    static let fm=FileManager.default
    static func folder() throws -> URL {
        guard let root=fm.containerURL(forSecurityApplicationGroupIdentifier:group) else {
            throw Problem("Kelebek için ortak uygulama grubu etkin değil.")
        }
        let dir=root.appendingPathComponent("Inbox",isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        return dir
    }
    static func submit(_ raw:String) throws {
        let u=try SocialLink.input(raw)
        guard u.scheme=="https" else {throw Problem("Güvenli bir HTTPS bağlantısı seçin.")}
        let data=Data(u.absoluteString.utf8)
        let id=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        try data.write(to:try folder().appendingPathComponent(id+".link"),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    static func pending()->[(URL,URL)] {
        guard let root=try? folder(),let files=try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) else{return []}
        return files.sorted{$0.lastPathComponent<$1.lastPathComponent}.compactMap { path in
            guard path.pathExtension=="link",let raw=try? String(contentsOf:path,encoding:.utf8),
                  let u=try? checked(raw),u.scheme=="https" else{return nil}
            return (path,u)
        }
    }
}
