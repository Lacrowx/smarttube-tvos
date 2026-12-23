import Foundation

extension PhonePage {
    /// A sign-in prompt that signs nothing in: the page's Done button ends it.
    func promptDevices() {
        guard let page = url.flatMap({ URL(string: $0.replacing("/#", with: "/?prompt#")) }) else { return }
        prompt.open(page)
    }
}
