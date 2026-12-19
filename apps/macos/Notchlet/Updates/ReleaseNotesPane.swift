import SwiftUI

/// Opens the notch once after an update; Got it hands it back to usage.
struct ReleaseNotesPane: View {
    let updater: UpdateController

    var body: some View {
        if let notes = updater.releaseNotes {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    Text("What's new in Notchlet \(notes.version)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    NotchPillButton("Got it") {
                        withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
                            updater.acknowledgeReleaseNotes()
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(notes.headlines.enumerated()), id: \.offset) { _, headline in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(verbatim: "•")
                                .foregroundStyle(.white.opacity(0.45))
                            // Entries name settings and folders in `code`.
                            Text((try? AttributedString(markdown: headline)) ?? AttributedString(headline))
                                .foregroundStyle(.white.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 12))
                    }
                }
                if notes.moreCount > 0 {
                    HoverTextButton("\(notes.moreCount) more in the changelog") {
                        NSWorkspace.shared.open(ReleaseNotes.changelogURL)
                    }
                }
            }
            .transition(.opacity)
        }
    }
}
