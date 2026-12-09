import AppKit
import SwiftUI

/// The window a model is shown in, as the app sees it (`AppShared`): the model told its `NSWindow`, the app told
/// when it comes to the front (the order a link and `app_control` choose by) and when it closes (named no more,
/// and what it held of a project given back).
struct WindowKeeper: NSViewRepresentable {
    var model: AppModel

    func makeNSView(context: Context) -> Tracker { Tracker(model: model) }
    func updateNSView(_ view: Tracker, context: Context) {}

    final class Tracker: NSView {
        private weak var model: AppModel?
        private var observers: [NSObjectProtocol] = []

        init(model: AppModel) {
            self.model = model
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            model?.nsWindow = window
            if let model { model.shared.shownAgain(model) }
            if window.isKeyWindow, let model { model.shared.cameForward(model) }
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let model = self?.model else { return }
                    model.shared.cameForward(model)
                }
            })
            observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model?.windowClosed() }
            })
        }
    }
}
