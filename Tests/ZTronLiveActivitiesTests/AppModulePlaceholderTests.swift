#if os(iOS)
import AVFAudio
import Testing
import UserNotifications
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// Runs unhosted too (the package scheme on every simulator leg): the module links and the pure mappings hold. The
/// T-SYS families (`System*Tests.swift`) need the xcodegen test host (SPEC §13.2 P4, Appendix C-12).
@Suite struct AppModuleLinks {
    @Test func centerModesAreCopies() {
        let plain = AlarmCenter.system
        let critical = plain.withCriticalAlerts()
        #expect(critical.criticalAlerts)
        #expect(plain.criticalAlerts == false && plain.forwardingNotifications().forwarding)
        #expect(SilentModeProbe.onThreshold < SilentModeProbe.offThreshold)
        #expect(KeepAlive.horizon == .hours(2))
    }

    @Test func triggersFollowTheSpec() {
        let calendar = Calendar(identifier: .gregorian)
        let date = Date(timeIntervalSince1970: 1_800_000_000.7)
        let exact = NotificationRung.trigger(for: .at(date), calendar: calendar) as? UNCalendarNotificationTrigger
        #expect(exact?.repeats == false && exact?.dateComponents.second == calendar.component(.second, from: date))
        let weekly = NotificationRung.trigger(for: .weekly(weekday: .friday, hour: 6, minute: 5)) as? UNCalendarNotificationTrigger
        #expect(weekly?.repeats == true && weekly?.dateComponents.weekday == 6 && weekly?.dateComponents.hour == 6 && weekly?.dateComponents.minute == 5)
        let repeating = NotificationRung.trigger(for: .repeating(every: .minutes(2))) as? UNTimeIntervalNotificationTrigger
        #expect(repeating?.repeats == true && repeating?.timeInterval == 120)
        let name = AVAudioSession.interruptionNotification
        #expect(AudioSessionLease.interruption(of: Notification(name: name)) == nil)
        #expect(AudioSessionLease.interruption(of: Notification(name: name, object: nil, userInfo: [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])) == .began)
        #expect(AudioSessionLease.interruption(of: Notification(name: name, object: nil, userInfo: [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
            AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])) == .ended(shouldResume: true))
        #expect(AudioSessionLease.interruption(of: Notification(name: name, object: nil, userInfo: [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue])) == .ended(shouldResume: false))
    }
}
#endif
