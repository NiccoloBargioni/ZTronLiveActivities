#if os(iOS)
import Foundation
import SwiftUI
import ZTronLiveActivitiesActivity

// The Dynamic Island regions of `CountdownPresentation` (SPEC §8.2, §8.4): compact leading = artwork or the `timer`
// symbol, compact trailing = countdown, minimal = ring progress, expanded = leading artwork, center title and countdown,
// trailing Stop, bottom progress. The trailing and bottom regions are built directly in `CountdownPresentation`.

struct CountdownCompactLeading: View {
    let snapshot: ActivitySnapshot
    let accent: Color
    let showsArtwork: Bool

    var body: some View {
        if showsArtwork, let image = snapshot.artwork(maxPixels: 60) {
            Artwork(image: image, title: snapshot.title, side: 20, radius: 5)
        } else {
            Image(systemName: "timer")
                .font(.body.weight(.semibold))
                .foregroundStyle(accent)
        }
    }
}

struct CountdownMinimal: View {
    let snapshot: ActivitySnapshot
    let accent: Color

    var body: some View {
        switch CountdownDisplay(snapshot) {
        case .counting, .waiting:
            TimerProgress(display: CountdownDisplay(snapshot), accent: accent, circular: true)
        case .timesUp:
            Image(systemName: "bell.fill").foregroundStyle(accent)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary)
        case .paused:
            Image(systemName: "pause.circle.fill").foregroundStyle(accent)
        }
    }
}

struct CountdownExpandedLeading: View {
    let snapshot: ActivitySnapshot
    let accent: Color
    let showsArtwork: Bool

    var body: some View {
        if showsArtwork, let image = snapshot.artwork(maxPixels: 132) {
            Artwork(image: image, title: snapshot.title, side: 44, radius: 10)
        } else {
            Image(systemName: "timer")
                .font(.title2.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
        }
    }
}

struct CountdownExpandedCenter: View {
    let snapshot: ActivitySnapshot
    let accent: Color

    var body: some View {
        let display = CountdownDisplay(snapshot)
        VStack(alignment: .leading, spacing: 2) {
            Text(snapshot.title)
                .font(.headline)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if case .waiting = display {
                    Text("Next in")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                CountdownText(display: display, compact: false)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(accent)
                if case .waiting(_, _, let occurrence, let total?) = display {
                    Text("\(occurrence) of \(total)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(CountdownPresentation.accessibilityLabel(for: snapshot, now: Date())))
    }
}
#endif
