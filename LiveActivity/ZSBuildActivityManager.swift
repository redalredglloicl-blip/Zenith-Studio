import Foundation
import UIKit
import UserNotifications
#if canImport(ActivityKit)
import ActivityKit
#endif

// Explicit Objective-C name: the default Swift runtime name is module-qualified
// (ZenithStudioLiveActivity.ZSBuildActivityManager), which does not match the
// hand-written @interface ZSBuildActivityManager in App/StudioLanguage.m and
// leaves _OBJC_CLASS_$_ZSBuildActivityManager undefined at link time.
@objc(ZSBuildActivityManager) final class ZSBuildActivityManager: NSObject {
    @objc static let shared = ZSBuildActivityManager()
    private var activity: AnyObject?
    private var title = "Zenith Studio"
    private var lastUpdate = Date.distantPast
    private var lastFraction = -1.0

    @objc func requestNotificationPermission() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }
    }

    @objc func start(title: String, stage: String) {
        self.title = title
        requestNotificationPermission()
        lastUpdate = .distantPast
        lastFraction = -1
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *) {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            if let existing = activity as? Activity<ZSBuildActivityAttributes> {
                Task {
                    if #available(iOS 16.2, *) {
                        await existing.end(nil, dismissalPolicy: .immediate)
                    } else {
                        await existing.end(using: nil, dismissalPolicy: .immediate)
                    }
                }
            }
            let state = ZSBuildActivityAttributes.ContentState(
                stage: stage, fraction: 0, elapsedSeconds: 0,
                remainingSeconds: -1, finished: false, success: false)
            do {
                if #available(iOS 16.2, *) {
                    activity = try Activity.request(
                        attributes: ZSBuildActivityAttributes(title: title),
                        content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(120)),
                        pushType: nil)
                } else {
                    activity = try Activity.request(
                        attributes: ZSBuildActivityAttributes(title: title),
                        contentState: state, pushType: nil)
                }
            } catch {
                activity = nil
            }
        }
        #endif
    }

    @objc func update(stage: String, fraction: Double, elapsed: Int, remaining: Int) {
        let now = Date()
        guard now.timeIntervalSince(lastUpdate) >= 1 || abs(fraction - lastFraction) >= 0.02 else { return }
        lastUpdate = now
        lastFraction = fraction
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *), let current = activity as? Activity<ZSBuildActivityAttributes> {
            let state = ZSBuildActivityAttributes.ContentState(
                stage: stage, fraction: min(1, max(0, fraction)),
                elapsedSeconds: elapsed, remainingSeconds: remaining,
                finished: false, success: false)
            Task {
                if #available(iOS 16.2, *) {
                    await current.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(120)))
                } else {
                    await current.update(using: state)
                }
            }
        }
        #endif
    }

    @objc func finish(success: Bool, stage: String, elapsed: Int) {
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *), let current = activity as? Activity<ZSBuildActivityAttributes> {
            let state = ZSBuildActivityAttributes.ContentState(
                stage: stage, fraction: success ? 1 : max(0, lastFraction),
                elapsedSeconds: elapsed, remainingSeconds: 0,
                finished: true, success: success)
            Task {
                if #available(iOS 16.2, *) {
                    await current.end(ActivityContent(state: state, staleDate: nil),
                                      dismissalPolicy: .after(Date().addingTimeInterval(60)))
                } else {
                    await current.end(using: state, dismissalPolicy: .after(Date().addingTimeInterval(60)))
                }
            }
        }
        #endif
        activity = nil
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = stage
        content.sound = .default
        let request = UNNotificationRequest(identifier: "zenith-build-\(UUID().uuidString)",
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
