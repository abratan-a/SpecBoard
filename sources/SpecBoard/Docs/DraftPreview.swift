import Foundation
import Observation

/// What the preview beside a body being written shows of it: the body as it was when typing last stopped for
/// `pause`, not each letter — the page is made again, its values asked of the core and loaded again each time
/// it changes, and a diagram's script with it. While typing goes on, the one before stays. What it starts
/// with, and what is shown at once (`show`), is there at once.
@MainActor
@Observable
final class DraftPreview {
    private(set) var text: String
    /// How many times what was typed came to be shown: what a test counts.
    @ObservationIgnored private(set) var changes = 0
    @ObservationIgnored let pause: Duration
    @ObservationIgnored private var waiting: Task<Void, Never>?

    init(_ text: String = "", pause: Duration = .milliseconds(200)) {
        self.text = text
        self.pause = pause
    }

    /// What is typed now: shown once typing stops for `pause`.
    func type(_ text: String) {
        waiting?.cancel()
        waiting = Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.put(text)
        }
    }

    /// Shown at once: the body as writing begins, or as it is written in from elsewhere.
    func show(_ text: String) {
        waiting?.cancel()
        waiting = nil
        self.text = text
    }

    private func put(_ typed: String) {
        guard typed != text else { return }
        text = typed
        changes += 1
    }
}
