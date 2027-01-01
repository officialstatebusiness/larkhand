import Foundation

/// Your own voice shortcuts: "when I say good morning, do open Mail then open Calendar".
/// A shortcut only ever expands into Larkhand's existing commands, so every confirmation still applies.
@MainActor
final class MyCommands: ObservableObject {
    static let shared = MyCommands()

    struct Shortcut: Codable, Identifiable, Equatable {
        var id = UUID()
        var trigger: String
        var action: String
    }

    @Published private(set) var shortcuts: [Shortcut] = []
    private let store: UserDefaults
    private let key = "myCommands"
    /// Set by the app: true when Larkhand understands a sentence (used to check a shortcut's action).
    var understands: (String) -> Bool = { _ in true }

    init(store: UserDefaults = .standard) {
        self.store = store
        if let data = store.data(forKey: key), let saved = try? JSONDecoder().decode([Shortcut].self, from: data) {
            shortcuts = saved
        }
    }

    static func normalize(_ s: String) -> String { Wording.simplify(s) }

    /// The action for a heard sentence, if it is exactly one of your shortcuts.
    func action(for heard: String) -> String? {
        let n = MyCommands.normalize(heard)
        return shortcuts.first { MyCommands.normalize($0.trigger) == n }?.action
    }

    enum Problem: Error, Equatable { case empty, actionNotUnderstood, loops }

    @discardableResult
    func add(trigger: String, action: String) -> Result<Shortcut, Problem> {
        let t = trigger.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.")))
        let a = action.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.")))
        guard !t.isEmpty, !a.isEmpty else { return .failure(.empty) }
        guard MyCommands.normalize(t) != MyCommands.normalize(a) else { return .failure(.loops) }
        guard understands(a) else { return .failure(.actionNotUnderstood) }
        shortcuts.removeAll { MyCommands.normalize($0.trigger) == MyCommands.normalize(t) }
        let s = Shortcut(trigger: t, action: a)
        shortcuts.append(s)
        save()
        return .success(s)
    }

    @discardableResult
    func remove(trigger: String) -> Bool {
        let before = shortcuts.count
        let n = MyCommands.normalize(trigger)
        shortcuts.removeAll { MyCommands.normalize($0.trigger) == n || Wording.fit(spoken: n, name: $0.trigger) > 0.9 }
        save()
        return shortcuts.count < before
    }

    func remove(id: UUID) {
        shortcuts.removeAll { $0.id == id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(shortcuts) { store.set(data, forKey: key) }
    }
}
