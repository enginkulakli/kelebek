import UIKit
import UniformTypeIdentifiers

final class ShareViewController:UIViewController {
    private let label=UILabel()
    override func viewDidLoad(){
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        label.text="Bağlantı okunuyor…";label.numberOfLines=0;label.textAlignment = .center
        label.font = .preferredFont(forTextStyle:.headline)
        let done=UIButton(type:.system)
        done.setTitle("Kapat",for:.normal)
        done.addTarget(self,action:#selector(close),for:.touchUpInside)
        let stack=UIStackView(arrangedSubviews:[label,done])
        stack.axis = .vertical;stack.spacing=20;stack.translatesAutoresizingMaskIntoConstraints=false
        view.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerYAnchor.constraint(equalTo:view.centerYAnchor),
                                    stack.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:24),
                                    stack.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-24)])
        let providers=(extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap{$0.attachments ?? []}
        for type in [UTType.url,UTType.plainText] {
            if let provider=providers.first(where:{$0.hasItemConformingToTypeIdentifier(type.identifier)}) {
                provider.loadItem(forTypeIdentifier:type.identifier,options:nil){item,_ in
                    let raw=(item as? URL)?.absoluteString ?? (item as? String) ?? ""
                    DispatchQueue.main.async {
                        do {try Inbox.submit(raw); self.label.text="Kelebek’e eklendi. Uygulamayı açıp Safari’den gelenler bölümünden kaliteyi seçin."}
                        catch {self.label.text=error.localizedDescription}
                    }
                }
                return
            }
        }
        label.text="Paylaşılabilir bir bağlantı bulunamadı."
    }
    @objc private func close(){extensionContext?.completeRequest(returningItems:nil)}
}
