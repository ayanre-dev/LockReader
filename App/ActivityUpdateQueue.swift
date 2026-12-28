@MainActor
final class ActivityUpdateQueue {
    private var tail: Task<Void, Never>?

    func run<Result: Sendable>(_ operation: @escaping @MainActor () async -> Result) async -> Result {
        let previous = tail
        let next = Task { @MainActor in
            await previous?.value
            return await operation()
        }
        tail = Task { @MainActor in _ = await next.value }
        return await next.value
    }
}
