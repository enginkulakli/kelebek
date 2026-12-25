import SafariServices

final class SafariHandler:NSObject,NSExtensionRequestHandling {
    func beginRequest(with context:NSExtensionContext) {
        let request=(context.inputItems.first as? NSExtensionItem)?.userInfo?[SFExtensionMessageKey] as? [String:String]
        let result=NSExtensionItem()
        do {
            try Inbox.submit(request?["url"] ?? "")
            result.userInfo=[SFExtensionMessageKey:["ok":true]]
        } catch {result.userInfo=[SFExtensionMessageKey:["error":error.localizedDescription]]}
        context.completeRequest(returningItems:[result])
    }
}
