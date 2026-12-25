import SwiftUI

/// What the notch shows of Your 2026: the question before the show and the
/// image after it. The show itself is a window of its own.
struct YearPane: View {
    static let imageWidth: CGFloat = 616

    let year: YourYear
    /// What the notch opened for, which `year` has already left by the time
    /// the notch closes.
    let stage: YourYear.Stage
    let notchHeight: CGFloat

    var body: some View {
        switch stage {
        case let .asking(question, picture):
            YearQuestionPane(year: year, question: question, picture: picture)
        case let .finished(image):
            finished(image)
        case .closed, .playing:
            EmptyView()
        }
    }

    private func finished(_ image: CGImage) -> some View {
        VStack(spacing: 13) {
            Image(decorative: image, scale: 1)
                .resizable()
                .aspectRatio(YearImage.size, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 10))
            HStack(spacing: 8) {
                NotchPillButton(year.copied ? "Copied" : "Copy", isMain: true) { year.copy() }
                NotchPillButton("Save") { year.save() }
                Spacer()
                HoverTextButton("Play again") { year.play() }
                    .padding(.trailing, 6)
                NotchPillButton("Done") { year.close() }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, notchHeight + 8)
        .padding(.bottom, 14)
    }
}

private struct YearQuestionPane: View {
    /// Ignored for this long is the same as Later.
    private static let patience: Duration = .seconds(12)

    let year: YourYear
    let question: YearQuestion
    let picture: CGImage

    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 0) {
            Image(decorative: picture, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(height: 182)
                .clipped()
                .mask(LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.08), .init(color: .black, location: 0.34),
                        .init(color: .black, location: 0.64), .init(color: .clear, location: 0.98),
                    ],
                    startPoint: .top, endPoint: .bottom
                ))
                // The notch is narrower than its top edge.
                .padding(.horizontal, NotchGeometry.notchTopCornerRadius)
                .padding(.top, 14)
            HStack(spacing: 14) {
                Text("Your \(String(question.year)) is here")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                HoverTextButton(question.isLast ? "No thanks" : "Later") { year.close() }
                NotchPillButton("Play", isMain: true) { year.play() }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .task(id: isHovering) {
            guard !isHovering, await (try? Task.sleep(for: Self.patience)) != nil else { return }
            year.close()
        }
    }
}
