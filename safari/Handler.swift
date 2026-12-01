import SafariServices
@objc(SafariWebExtensionHandler)
final class SafariWebExtensionHandler:NSObject,NSExtensionRequestHandling {
    func beginRequest(with context:NSExtensionContext){
        let item=context.inputItems.first as? NSExtensionItem
        let envelope=item?.userInfo?[SFExtensionMessageKey] as? [String:Any]
        func reply(_ value:[String:Any]){
            let result=NSExtensionItem()
            result.userInfo=[SFExtensionMessageKey:value]
            context.completeRequest(returningItems:[result],completionHandler:nil)
        }
        Self.receive(envelope,reply:reply)
    }
    static func receive(_ envelope:[String:Any]?,reply:@escaping ([String:Any])->Void){
        guard let key=envelope?["key"] as? String,let body=envelope?["request"] as? [String:Any] else{reply(["error":"Geçersiz Safari isteği."]);return}
        SafariChannel.request(body,secret:key,done:reply)
    }
}
