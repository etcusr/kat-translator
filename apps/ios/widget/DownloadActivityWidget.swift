import ActivityKit
import WidgetKit
import SwiftUI

@main struct DownloadActivityBundle: WidgetBundle {
    var body: some Widget {
        ModelDownloadActivity()
        #if KAT_CHAT_SHORTCUT
        ChatRecordingActivity()
        #endif
    }
}
struct ModelDownloadActivity: Widget {
    private let accent = KatTheme.accent
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(context.state.title, systemImage: context.state.symbol).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Text(context.state.fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                }
                Text(context.state.detail).font(.caption).lineLimit(1)
                DownloadActivityProgress(fraction: context.state.fraction)
                HStack {
                    Text(context.state.bytes).monospacedDigit()
                    Spacer()
                    Text("Kat translator")
                }.font(.caption).foregroundStyle(.secondary)
                if context.isStale && !context.state.finished {
                    Text(context.attributes.staleMessage).font(.caption2).foregroundStyle(.secondary)
                }
            }.padding(12)
                .activityBackgroundTint(KatTheme.background)
                .activitySystemActionForegroundColor(.white)
                .foregroundStyle(.white)
                .widgetURL(URL(string: "kattranslator://downloads"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Kat translator", systemImage: context.state.symbol).font(.headline).foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.detail).font(.caption).lineLimit(1)
                        DownloadActivityProgress(fraction: context.state.fraction)
                        Text(context.state.bytes).font(.caption2).monospacedDigit()
                        if context.isStale && !context.state.finished {
                            Label(context.attributes.staleMessage, systemImage: "clock")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.symbol).foregroundStyle(accent)
            } compactTrailing: {
                if context.isStale && !context.state.finished {
                    Image(systemName: "clock")
                        .accessibilityLabel(context.attributes.staleMessage)
                } else {
                    Text(context.state.fraction, format: .percent.precision(.fractionLength(0))).font(.caption2).monospacedDigit()
                }
            } minimal: {
                Image(systemName: context.state.symbol).foregroundStyle(accent)
            }.widgetURL(URL(string: "kattranslator://downloads")).keylineTint(accent)
        }
    }
}

/// A plain, bounded progress bar also works when Live Activity updates are infrequent.
struct DownloadActivityProgress: View {
    let fraction: Double
    private var progress: Double { fraction.isFinite ? min(1, max(0, fraction)) : 0 }
    var body: some View {
        ProgressView(value: progress).tint(KatTheme.accent)
    }
}

#if KAT_CHAT_SHORTCUT
private struct ChatRecordingActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChatRecordingAttributes.self) { context in
            HStack {
                Label("Kat-chat", systemImage: "mic.fill").foregroundStyle(.red)
                Spacer()
                Text(context.attributes.until, style: .timer).monospacedDigit()
                    .multilineTextAlignment(.trailing)
            }.padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Kat-chat", systemImage: "mic.fill").foregroundStyle(.red)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.until, style: .timer).monospacedDigit()
                }
            } compactLeading: {
                Image(systemName: "mic.fill").foregroundStyle(.red)
            } compactTrailing: {
                Text(context.attributes.until, style: .timer).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75).frame(width: 50)
            } minimal: {
                Image(systemName: "mic.fill").foregroundStyle(.red)
            }
        }
    }
}
#endif
