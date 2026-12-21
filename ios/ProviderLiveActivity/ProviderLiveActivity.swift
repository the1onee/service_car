import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ProviderLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: ProviderRequestAttributes.self) { context in
      HStack(spacing: 12) {
        Image(systemName: "bell.badge.fill")
          .font(.title2)
          .foregroundStyle(Color.accentColor)
          .accessibilityHidden(true)
        Text(heading(for: context)).font(.headline).lineLimit(2)
        Spacer()
        countdown(for: context)
      }
      .padding()
      .widgetURL(context.attributes.offerLink.url)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Image(systemName: "bell.badge.fill")
            .foregroundStyle(Color.accentColor)
            .accessibilityHidden(true)
        }
        DynamicIslandExpandedRegion(.trailing) {
          countdown(for: context)
        }
        DynamicIslandExpandedRegion(.bottom) {
          Text(heading(for: context))
            .font(.headline)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      } compactLeading: {
        Image(systemName: "bell.badge.fill").foregroundStyle(Color.accentColor)
      } compactTrailing: {
        countdown(for: context)
      } minimal: {
        Image(systemName: "bell.badge.fill").foregroundStyle(Color.accentColor)
      }
      .widgetURL(context.attributes.offerLink.url)
    }
  }

  private func heading(for context: ActivityViewContext<ProviderRequestAttributes>) -> String {
    if context.isStale { return "العرض لم يعد نشطًا" }
    let service = context.state.serviceTitle
    return service.isEmpty || service == "طلب خدمة" ? "طلب خدمة جديد" : "طلب جديد: \(service)"
  }

  @ViewBuilder
  private func countdown(for context: ActivityViewContext<ProviderRequestAttributes>) -> some View {
    let now = Date()
    if !context.isStale, let expiration = context.state.expiration, expiration > now {
      Text(timerInterval: now...expiration, pauseTime: expiration, countsDown: true)
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .frame(maxWidth: 76)
        .accessibilityLabel("الوقت المتبقي")
    }
  }
}
