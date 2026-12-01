import ActivityKit
import Security
import SwiftUI
import WidgetKit

/// Spike S0.1b: proves that a widget extension and a Live Activity survive free signing,
/// and whether the App Group or a shared keychain group is shared between processes.
struct SpikeEntry: TimelineEntry {
    let date: Date
    let groupAvailable: Bool
    let lastPlayedAt: Date?
    let keychainLine: String
}

struct SpikeProvider: TimelineProvider {
    func placeholder(in context: Context) -> SpikeEntry {
        SpikeEntry(date: .now, groupAvailable: true, lastPlayedAt: nil, keychainLine: "Portachiavi: …")
    }

    func getSnapshot(in context: Context, completion: @escaping (SpikeEntry) -> Void) {
        completion(Self.makeEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SpikeEntry>) -> Void) {
        let entry = Self.makeEntry()
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
    }

    private static func makeEntry() -> SpikeEntry {
        let defaults = SpikeShared.groupDefaults
        defaults?.set(Date.now.timeIntervalSince1970, forKey: SpikeShared.widgetRenderedKey)
        let last = defaults?.object(forKey: SpikeShared.lastPlayedKey) as? Double
        return SpikeEntry(
            date: .now,
            groupAvailable: SpikeShared.groupContainerAvailable,
            lastPlayedAt: last.map { Date(timeIntervalSince1970: $0) },
            keychainLine: keychainProbe()
        )
    }

    /// Writes this render's time for the app and reads the app's last write: proves both directions.
    private static func keychainProbe() -> String {
        let written = SharedKeychain.write(.now, key: SharedKeychain.widgetRenderKey)
        let fromApp = SharedKeychain.read(key: SharedKeychain.appWriteKey)
        if let date = fromApp.date {
            return "Portachiavi: ok \(date.formatted(date: .omitted, time: .shortened))"
        }
        let status = written == errSecSuccess ? fromApp.status : written
        return "Portachiavi: \(SharedKeychain.label(status))"
    }
}

struct SpikeWidgetView: View {
    let entry: SpikeEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Sonance", systemImage: "opticaldisc")
                .font(.headline)
            Text(entry.groupAvailable ? "App Group: ok" : "App Group: NO")
                .font(.caption)
            Text(entry.keychainLine)
                .font(.caption2)
            if let last = entry.lastPlayedAt {
                Text("Play: \(last.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2)
            } else {
                Text("Nessun play")
                    .font(.caption2)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct SonanceSpikeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SonanceSpikeWidget", provider: SpikeProvider()) { entry in
            SpikeWidgetView(entry: entry)
        }
        .configurationDisplayName("Sonance (spike)")
        .description("Verifica widget e App Group.")
        .supportedFamilies([.systemSmall])
    }
}

struct PlaybackLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PlaybackActivityAttributes.self) { context in
            HStack {
                Image(systemName: context.state.isPlaying ? "opticaldisc.fill" : "pause.circle")
                Text(context.attributes.title)
                Spacer()
                Text(context.state.isPlaying ? "In riproduzione" : "In pausa")
                    .font(.caption)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.title)
                }
            } compactLeading: {
                Image(systemName: "opticaldisc")
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "play.fill" : "pause.fill")
            } minimal: {
                Image(systemName: "opticaldisc")
            }
        }
    }
}

@main
struct SonanceWidgetBundle: WidgetBundle {
    var body: some Widget {
        SonanceSpikeWidget()
        PlaybackLiveActivity()
    }
}
