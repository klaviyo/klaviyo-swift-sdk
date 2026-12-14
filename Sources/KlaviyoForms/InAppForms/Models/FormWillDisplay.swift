//
//  FormWillDisplay.swift
//  klaviyo-swift-sdk
//

/// Metadata for an in-app form requested for display.
public struct FormWillDisplay: Sendable {
    public let formId: String
    public let formName: String
    public let formType: String
}

/// The pending display decision for one bridge request.
@MainActor
@_spi(KlaviyoPrivate)
public final class FormDisplayReply {
    private var deliverDecision: ((Bool) -> Void)?
    private var completionHandlers: [() -> Void] = []

    init(_ deliverDecision: @escaping (Bool) -> Void) {
        self.deliverDecision = deliverDecision
    }

    /// Completes the request. Only the first decision is used.
    public func resolve(_ allowed: Bool) {
        guard let deliverDecision else { return }
        self.deliverDecision = nil
        let handlers = completionHandlers
        completionHandlers.removeAll()
        handlers.forEach { $0() }
        deliverDecision(allowed)
    }

    /// Calls the handler when the request finishes, including on timeout.
    /// If the request has already finished, the handler is called immediately.
    public func onFinished(_ handler: @escaping () -> Void) {
        guard deliverDecision != nil else {
            handler()
            return
        }
        completionHandlers.append(handler)
    }
}
