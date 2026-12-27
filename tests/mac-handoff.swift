import Foundation
@main struct Test {
    static func main() throws {
        guard let home=ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],support.path.hasPrefix(home+"/") else{exit(2)}
        let folder=URL(fileURLWithPath:home).appendingPathComponent("output")
        let input=URL(fileURLWithPath:CommandLine.arguments[1])
        let messages=try JSONSerialization.jsonObject(with:Data(contentsOf:input)) as! [[String:Any]]
        let id=UUID(uuidString:messages[0]["jobId"] as! String)!
        for message in messages {
            let result=try BrowserTransfers.shared.handle(message["action"] as! String,id,message)
            precondition(result["ok"] as? Bool==true)
        }
        // All subsequent operations use only persisted data, with no Safari process.
        let data=try Data(contentsOf:inbox.appendingPathComponent(id.uuidString+".json"))
        let job=try JSONDecoder().decode(Job.self,from:data)
        precondition(job.hlsOrigin != nil && job.browserTracks != nil)
        let control=TransferControl()
        do {
            _=try download(job,folder:folder,control:control){fraction,_ in if fraction>0 {control.stop()}}
            fatalError("Pause failed")
        } catch is Paused {}
        precondition(hasPartialTransfer(job,folder))
        let resumed=try JSONDecoder().decode(Job.self,from:data)
        let output=try download(resumed,folder:folder){_,detail in print(detail)}
        let path=try output.verifiedURL()
        precondition(fm.fileExists(atPath:path.path))
        try removeBrowserInputs(job)
        print("MAC_HLS_RESUME_OK",path.lastPathComponent)
    }
}
