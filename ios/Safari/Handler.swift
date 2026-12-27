import SafariServices

final class SafariHandler:NSObject,NSExtensionRequestHandling {
    func beginRequest(with context:NSExtensionContext) {
        let request=(context.inputItems.first as? NSExtensionItem)?.userInfo?[SFExtensionMessageKey] as? [String:Any]
        let result=NSExtensionItem()
        do {
            if let request,request["action"] != nil {
                result.userInfo=[SFExtensionMessageKey:try SafariVOD.handle(request)]
            } else {
                try Inbox.submit(request?["url"] as? String ?? "",playerOrigin:request?["playerOrigin"] as? String)
                result.userInfo=[SFExtensionMessageKey:["ok":true]]
            }
        } catch {result.userInfo=[SFExtensionMessageKey:["error":error.localizedDescription]]}
        context.completeRequest(returningItems:[result])
    }
}
