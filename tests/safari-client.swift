import Foundation
@main struct SafariClient {
    static func main()throws{
        let data=FileHandle.standardInput.readDataToEndOfFile()
        let message=try JSONSerialization.jsonObject(with:data) as? [String:Any]
        SafariWebExtensionHandler.receive(message){result in
            if let data=try? JSONSerialization.data(withJSONObject:result){FileHandle.standardOutput.write(data)}
            exit(0)
        }
        RunLoop.main.run()
    }
}
