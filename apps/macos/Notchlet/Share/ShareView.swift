import AppKit
import SwiftUI

/// The image on the left at three quarters of its size, the choices on the
/// right. A choice that cannot apply right now is not shown at all.
struct ShareView: View {
    @Bindable var model: ShareModel

    static let sidebarWidth: CGFloat = 290
    static let stagePadding: CGFloat = 28

    var body: some View {
        HStack(spacing: 0) {
            stage
            Rectangle()
                .fill(.black)
                .frame(width: 1)
            sidebar
                .frame(width: Self.sidebarWidth)
        }
        .frame(width: ShareWindowController.contentSize.width, height: ShareWindowController.contentSize.height)
        .background(Color(white: 0.12))
    }

    private var stage: some View {
        GeometryReader { proxy in
            let scale = min(
                (proxy.size.width - 2 * Self.stagePadding) / ShareImage.size.width,
                (proxy.size.height - 2 * Self.stagePadding) / ShareImage.size.height
            )
            let size = CGSize(width: ShareImage.size.width * scale, height: ShareImage.size.height * scale)
            Group {
                if model.canExport {
                    ShareImage(
                        content: model.content, look: model.choices.look, palette: model.choices.palette,
                        calendar: model.history.calendar
                    )
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .clipShape(.rect(cornerRadius: 6))
                    .shadow(color: .black.opacity(0.5), radius: 18, y: 14)
                    .onDrag { model.dragItem() }
                } else {
                    Text(model.isReadingLogs ? "Reading your logs" : "No usage in this period")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: size.width, height: size.height)
                        .background(.white.opacity(0.03), in: .rect(cornerRadius: 6))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(Color(white: 0.08))
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            choices
            Spacer(minLength: 0)
            actions
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    @ViewBuilder
    private var choices: some View {
        let facts = model.facts
        if model.providers.count > 1 {
            row("Show") {
                Picker("Show", selection: Binding(get: { model.effectiveScope }, set: { model.scope = $0 })) {
                    Text("All providers").tag(UsageHistory.Scope.all)
                    ForEach(model.providers, id: \.id) { provider in
                        Text(provider.name).tag(UsageHistory.Scope.provider(provider.id))
                    }
                }
            }
        }
        row("Period") {
            Picker("Period", selection: $model.choices.period) {
                Text("Today").tag(UsageHistory.Range.today)
                Text("Last 7 days").tag(UsageHistory.Range.week)
                Text("Last 30 days").tag(UsageHistory.Range.month)
                Text("Last 12 months").tag(UsageHistory.Range.year)
            }
        }
        let leads = model.leads
        if leads.count > 1 {
            row("Lead with") {
                Picker("Lead with", selection: Binding(get: { facts.lead }, set: { model.choices.lead = $0 })) {
                    ForEach(leads, id: \.self) { lead in
                        Text(Self.name(lead)).tag(lead)
                    }
                }
            }
        }
        let charts = model.choices.charts(days: facts.days)
        if !charts.isEmpty {
            row("Chart") {
                Picker("Chart", selection: Binding(get: { facts.chart }, set: { model.choices.chart = $0 })) {
                    ForEach(charts, id: \.self) { chart in
                        Text(Self.name(chart)).tag(chart)
                    }
                }
            }
        }
        if model.choices.modelsApply {
            row("Models") {
                Toggle("Models", isOn: $model.choices.showsModels)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
        }
        row("Look") {
            Picker("Look", selection: $model.choices.look) {
                Text("Notch").tag(ShareChoices.Look.notch)
                Text("Poster").tag(ShareChoices.Look.poster)
            }
        }
        row("Color", isLast: true) {
            HStack(spacing: 11) {
                ForEach(ShareChoices.Palette.allCases, id: \.self) { palette in
                    swatch(palette)
                }
            }
        }
    }

    private func row(_ label: String, isLast: Bool = false, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.9))
            Spacer(minLength: 12)
            control()
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
        }
        .frame(height: 44)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            }
        }
    }

    private func swatch(_ palette: ShareChoices.Palette) -> some View {
        let isSelected = model.choices.palette == palette
        return Button {
            model.choices.palette = palette
        } label: {
            Circle()
                .fill(LinearGradient(colors: ShareStyle.swatch(palette), startPoint: .top, endPoint: .bottom))
                .frame(width: 20, height: 20)
                .overlay {
                    Circle()
                        .stroke(.white, lineWidth: 1.5)
                        .padding(-3.5)
                        .opacity(isSelected ? 1 : 0)
                }
        }
        .buttonStyle(.plain)
        .help(palette.rawValue.capitalized)
        .accessibilityLabel(palette.rawValue.capitalized)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button("Save…") {
                if let window = NSApp.keyWindow {
                    model.save(from: window)
                }
            }
            Button("Share…") { model.share() }
                .background(ShareAnchor(model: model))
            Button(model.copied ? "Copied" : "Copy image") { model.copy() }
                .buttonStyle(.borderedProminent)
                .frame(minWidth: 92)
        }
        .disabled(!model.canExport)
    }

    private static func name(_ lead: ShareChoices.Lead) -> String {
        switch lead {
        case .cost: "Cost"
        case .tokens: "Tokens"
        case .plan: "Plan"
        }
    }

    private static func name(_ chart: ShareChoices.Chart) -> String {
        switch chart {
        case .bars: "Bars"
        case .calendar: "Calendar"
        case .none: "None"
        }
    }
}

/// Gives the share picker a view to pop out of.
private struct ShareAnchor: NSViewRepresentable {
    let model: ShareModel

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        model.shareAnchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
