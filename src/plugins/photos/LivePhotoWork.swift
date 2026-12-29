import BackgroundTasks
import OSLog
import UIKit

// Each user action owns one assertion, never one per asset. The conversion
// journal permits only one active batch, so register its identifier once.
@MainActor
@objc(LuaLivePhotoWork)
public final class LivePhotoWork: NSObject {
    private static let identifier = (Bundle.main.bundleIdentifier ?? "") + ".livePhotos"
    private static let log = Logger(subsystem: identifier, category: "background")
    private static weak var current: LivePhotoWork?
    private let title: String
    private let total: Int
    private var completed: Int
    private var event: ((String) -> Void)?
    private var assertion = UIBackgroundTaskIdentifier.invalid
    private var suspended = false
    private var submitted = false

    #if !targetEnvironment(macCatalyst)
    private var continued: BGTask?

    @available(iOS 26.0, *)
    private static let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
        MainActor.assumeIsolated {
            guard let job = current, job.submitted, let task = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            job.submitted = false
            job.continued = task
            log.notice("Continued processing started")
            task.expirationHandler = { [weak job] in
                DispatchQueue.main.async { job?.cancel() }
            }
            task.progress.totalUnitCount = Int64(job.total)
            task.progress.completedUnitCount = Int64(job.completed)
            job.endAssertion()
            job.resume()
        }
    }
    #endif

    @objc public init(title: String, subtitle: String, completed: Int, total: Int, event: @escaping (String) -> Void) {
        self.title = title
        self.total = total
        self.completed = completed
        self.event = event
        super.init()
        Self.current = self
        NotificationCenter.default.addObserver(self, selector: #selector(activate),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(background),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        // Cover the handoff to the scheduler and devices without continued
        // processing. Never queue another invocation of the conversion.
        beginAssertion()
        #if !targetEnvironment(macCatalyst)
        if #available(iOS 26.0, *), Self.registered {
            let request = BGContinuedProcessingTaskRequest(identifier: Self.identifier, title: title, subtitle: subtitle)
            request.strategy = .fail
            submitted = true
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                submitted = false
                Self.log.notice("Using UIKit background time, scheduler error \((error as NSError).code)")
            }
        }
        #endif
    }

    private func beginAssertion() {
        guard assertion == .invalid else { return }
        assertion = UIApplication.shared.beginBackgroundTask(withName: title) { [weak self] in
            guard let self, self.assertion != .invalid else { return }
            self.endAssertion()
            guard UIApplication.shared.applicationState != .active else { return }
            self.suspended = true
            self.event?("suspend")
        }
    }

    private func endAssertion() {
        guard assertion != .invalid else { return }
        UIApplication.shared.endBackgroundTask(assertion)
        assertion = .invalid
    }

    @objc private func background() {
        event?("background")
    }

    @objc private func activate() {
        event?("foreground")
        guard suspended else { return }
        beginAssertion()
        resume()
    }

    private func resume() {
        guard suspended else { return }
        suspended = false
        event?("resume")
    }

    private func cancel() {
        let notify = event
        finish(false)
        notify?("cancel")
    }

    @objc public func update(_ count: Int) {
        completed = count
        #if !targetEnvironment(macCatalyst)
        if #available(iOS 26.0, *), let task = continued as? BGContinuedProcessingTask {
            task.progress.completedUnitCount = Int64(count)
        }
        #endif
    }

    @objc public func finish(_ success: Bool) {
        guard event != nil else { return }
        event = nil
        NotificationCenter.default.removeObserver(self)
        if Self.current === self { Self.current = nil }
        #if !targetEnvironment(macCatalyst)
        if submitted { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier) }
        if success { update(total) }
        continued?.setTaskCompleted(success: success)
        continued = nil
        #endif
        endAssertion()
    }
}
