import SwiftUI
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesWidget

/// A presentation declared outside the package (SPEC §8.2, R-10, CI job 5): plain generic views, no type erasure, the
/// default `init()` (Appendix C-2) and a keyline tint. It reads everything from the `ActivitySnapshot` it is given.
struct MinimalPresentation: ActivityPresentation {
    var keylineTint: Color? { .mint }

    func lockScreen(_ snapshot: ActivitySnapshot) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "alarm.fill")
                .font(.title2)
                .foregroundColor(.mint)
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.title).font(.headline)
                status(snapshot).font(.subheadline)
            }
            Spacer(minLength: 0)
        }
        .padding()
    }

    func expandedLeading(_ snapshot: ActivitySnapshot) -> some View {
        Image(systemName: "alarm.fill").foregroundColor(.mint)
    }

    func expandedTrailing(_ snapshot: ActivitySnapshot) -> some View {
        EmptyView()
    }

    func expandedCenter(_ snapshot: ActivitySnapshot) -> some View {
        Text(snapshot.title).font(.headline)
    }

    func expandedBottom(_ snapshot: ActivitySnapshot) -> some View {
        status(snapshot)
    }

    func compactLeading(_ snapshot: ActivitySnapshot) -> some View {
        Image(systemName: "alarm").foregroundColor(.mint)
    }

    func compactTrailing(_ snapshot: ActivitySnapshot) -> some View {
        status(snapshot).frame(maxWidth: 56)
    }

    func minimal(_ snapshot: ActivitySnapshot) -> some View {
        Image(systemName: "alarm").foregroundColor(.mint)
    }

    /// The phase in words, or a countdown the system updates on its own (`Text(_:style: .timer)`); a stale counting
    /// phase reads as ringing (§8.6).
    @ViewBuilder
    private func status(_ snapshot: ActivitySnapshot) -> some View {
        switch snapshot.phase {
        case .counting(_, let fire) where !snapshot.isStale:
            Text(fire, style: .timer).monospacedDigit()
        case .counting, .ringing:
            Text("Ringing")
        case .paused(let remaining):
            Text("Paused, \(Int(remaining.seconds)) s left")
        case .finished:
            Text("Done")
        case .waiting(let next, _, let occurrence, let total):
            Text("Round \(occurrence)\(total.map { " of \($0)" } ?? ""), next ") + Text(next, style: .timer)
        }
    }
}
