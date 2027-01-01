import AVFoundation
import AVKit
import SonanceCore
import SwiftUI

/// The output pill of the player: our glyph, and over it the system's picker, which draws nothing but takes the touch, opens
/// the list and speaks to VoiceOver. Its circle is filled while the music goes to an AirPlay device, as for the other modes
/// (ADR 0068 #7).
struct OutputPill: View {
    let player: PlayerModel
    /// Which of the hand's circles it stands on.
    let circle: Int
    let width: CGFloat
    @State private var isAirPlay: Bool = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.theme) private var theme

    var body: some View {
        GlyphView(.airplay)
            .foregroundStyle(isAirPlay ? theme.onAccent : theme.accent)
            .frame(width: width, height: 44)
            .background(isAirPlay ? theme.accent : Color.white.opacity(0.12), in: HandCircle(variant: circle, points: 44))
            .overlay { RoutePickerButton() }
            // The player counts the changes of the route on the main actor: no second observer of the session.
            .onChange(of: player.routeChanges, initial: true) { refresh() }
            // A device chosen before the first play gives no change to count once the session is on: read again when the
            // music starts or stops and when the app comes back.
            .onChange(of: player.isPlaying) { refresh() }
            .onChange(of: scenePhase) { refresh() }
    }

    /// Now, and once more when the session has had the time to switch on.
    private func refresh() {
        isAirPlay = Self.playsOverAirPlay()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            isAirPlay = Self.playsOverAirPlay()
        }
    }

    private static func playsOverAirPlay() -> Bool {
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            (port: AVAudioSessionPortDescription) -> Bool in port.portType == .airPlay
        }
    }
}

/// The system's output picker (AirPlay, Bluetooth, headphones) without its drawing: `AVRoutePickerView` opens the list by
/// itself and brings its own localized VoiceOver label. A clear tint and not `alpha`: a view that is almost transparent takes
/// no touches.
private struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = .clear
        view.activeTintColor = .clear
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "player.airplay"
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
