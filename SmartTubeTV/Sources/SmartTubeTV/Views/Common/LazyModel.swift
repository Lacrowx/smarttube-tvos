// MARK: - LazyModel
//
// Holds a screen's view model and builds it on first use. SwiftUI runs a view's `init` on every
// update of its parent, so a model built there (and the observer tasks it starts) would be built
// again each time and thrown away. `@State` keeps this cheap holder instead: only the first
// holder survives, and the model is built once, when the body first asks for it.

@MainActor
final class LazyModel<Model: AnyObject> {
    private var model: Model?

    func callAsFunction(_ make: () -> Model) -> Model {
        if let model { return model }
        let made = make()
        model = made
        return made
    }
}
