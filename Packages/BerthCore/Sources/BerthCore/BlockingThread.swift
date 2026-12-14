import Foundation

// Blocking calls on a Task starve the cooperative pool, which has one thread per core (3 on CI).
public func onBlockingThread<T: Sendable, Failure: Error>(_ work: @escaping @Sendable () throws(Failure) -> T) async throws(Failure) -> T {
    let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<T, Failure>, Never>) in
        DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: Result { () throws(Failure) -> T in try work() }) }
    }
    return try result.get()
}

public func assertingOffMain<T>(_ work: () throws -> T) rethrows -> T {
    #if DEBUG
    dispatchPrecondition(condition: .notOnQueue(.main))
    #endif
    return try work()
}
