#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesCore

/// The scene-phase hook every §9 modifier carries (SPEC §9.2, D-9, §6.4; Appendix C-21): the phase turning `.active`
/// runs one reconciliation plus probe through `Engine.sceneDidActivate()`, which coalesces the calls of every
/// modifier of one activation into a single run; `.background` tells the engine the scene left the foreground
/// (`setForeground(false)`: Live Activity requests are deferred, keep-alive may start). `.task(id: scenePhase)` runs
/// on appear with the current phase too, so modifiers appearing while the scene is active count as an activation and
/// coalesce with the others appearing in the same update.
struct SceneActivation: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.alarmCenter) private var center

    func body(content: Content) -> some View {
        content.task(id: scenePhase) {
            switch scenePhase {
            case .active:
                await center.engine.sceneDidActivate()
            case .background:
                await center.engine.setForeground(false)
            case .inactive:
                break
            @unknown default:
                break
            }
        }
    }
}

extension View {
    /// Attaches the §9.2 scene-phase hook.
    func observingScene() -> some View {
        modifier(SceneActivation())
    }
}
#endif
