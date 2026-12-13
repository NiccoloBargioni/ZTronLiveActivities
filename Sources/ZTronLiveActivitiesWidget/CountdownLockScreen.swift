#if os(iOS)
import Foundation
import SwiftUI
import ZTronLiveActivitiesActivity

/// The lock-screen layout of `CountdownPresentation` (SPEC §8.2): artwork · title + subtitle · countdown and progress ·
/// Stop. The text column carries the accessibility label (R-27); Stop stays its own element.
struct CountdownLockScreen: View {
    let snapshot: ActivitySnapshot
    let accent: Color
    let showsArtwork: Bool
    let showsSubtitle: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if showsArtwork, let image = snapshot.artwork(maxPixels: 168) {
                Artwork(image: image, title: snapshot.title, side: 56, radius: 12)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(snapshot.title)
                    .font(.headline)
                    .lineLimit(1)
                if showsSubtitle, !snapshot.subtitle.isEmpty {
                    Text(snapshot.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                PhaseRow(display: CountdownDisplay(snapshot), accent: accent)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(CountdownPresentation.accessibilityLabel(for: snapshot, now: Date())))
            Spacer(minLength: 8)
            StopControl(snapshot: snapshot, accent: accent, compact: false)
        }
        .padding(16)
    }
}

/// The phase line under the titles: a live countdown with its progress, "Time's up" on the accent, a dimmed "Done",
/// "Next in" with the next countdown and "n of total", or the paused remainder without animation.
struct PhaseRow: View {
    let display: CountdownDisplay
    let accent: Color

    var body: some View {
        switch display {
        case .counting:
            VStack(alignment: .leading, spacing: 4) {
                CountdownText(display: display, compact: false)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(accent)
                TimerProgress(display: display, accent: accent, circular: false)
            }
        case .timesUp(let pulsing):
            TimesUpBanner(accent: accent, pulsing: pulsing)
        case .done:
            Text("Done")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
                .opacity(0.6)
        case .waiting(_, _, let occurrence, let total):
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Next in")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    CountdownText(display: display, compact: false)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(accent)
                    if let total {
                        Text("\(occurrence) of \(total)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                TimerProgress(display: display, accent: accent, circular: false)
            }
        case .paused:
            HStack(spacing: 6) {
                Image(systemName: "pause.fill")
                CountdownText(display: display, compact: false)
                    .font(.title3.weight(.semibold))
            }
            .foregroundStyle(.secondary)
        }
    }
}

/// "Time's up" on the accent, pulsing while the activity is fresh (§8.6: a stale one stays still).
struct TimesUpBanner: View {
    let accent: Color
    let pulsing: Bool
    @State private var dimmed = false

    var body: some View {
        Text("Time's up")
            .font(.title3.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(accent)
                    .opacity(dimmed ? 0.55 : 1)
            )
            .onAppear {
                guard pulsing else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dimmed = true }
            }
    }
}
#endif
