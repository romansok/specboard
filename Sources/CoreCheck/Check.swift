import Core
import Foundation

@MainActor private(set) var failures = 0

/// `quietly` prints only failures, for things checked many times.
@MainActor
func check(_ ok: Bool, _ name: String, quietly: Bool = false) {
    if ok, quietly { return }
    print(ok ? "  ok   \(name)" : "  FAIL \(name)")
    if !ok { failures += 1 }
}

/// The error a refused change throws, or nil when it was accepted.
func refusal<T>(_ work: () throws -> T) -> StoreError? {
    do { _ = try work(); return nil } catch { return error as? StoreError }
}

func isInvalid(_ error: StoreError?) -> Bool { if case .invalid = error { true } else { false } }

/// Lets the app's own work run until something is true, or time runs out.
@MainActor
@discardableResult
func wait(_ seconds: Double = 5, until isDone: () -> Bool = { false }) -> Bool {
    let limit = Date().addingTimeInterval(seconds)
    while !isDone() {
        guard Date() < limit else { return false }
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }
    return true
}
