import ActivityKit
import SwiftUI
import WidgetKit

/// Spike S0.1b: proves that a widget extension and a Live Activity survive free signing,
/// and that the App Group is shared between processes.
struct SpikeEntry: TimelineEntry {
    let date: Date
    let groupAvailable: Bool
    let lastPlayedAt: Date?
}

struct SpikeProvider: TimelineProvider {
    func placeholder(in context: Context) -> SpikeEntry {
        SpikeEntry(date: .now, groupAvailable: true, lastPlayedAt: nil)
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
            lastPlayedAt: last.map { Date(timeIntervalSince1970: $0) }
        )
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
