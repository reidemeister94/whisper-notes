import SwiftUI

struct WelcomeFeatureRow: View {
    let icon: String
    let title: String
    let description: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundStyle(.tint)
                .frame(width: 40, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct WelcomeView: View {
    var onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
                .frame(height: 40)

            // App icon
            Image(systemName: "waveform")
                .font(.system(size: 56, weight: .medium))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            // Title
            Text("Welcome to WhisperNotes")
                .font(.largeTitle.bold())
                .padding(.top, 16)

            Text("Spoken notes, written down on your Mac.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 4)

            // Feature rows
            VStack(alignment: .leading, spacing: 20) {
                WelcomeFeatureRow(
                    icon: "mic",
                    title: "Speak, and it is written down",
                    description: "Press Record and talk. \(SpeechModel.name), an open speech model, transcribes on this Mac. "
                        + "WhisperNotes downloads it once, about \(SpeechModel.downloadSize); after that it works offline."
                )

                WelcomeFeatureRow(
                    icon: "folder",
                    title: "Folders and tags",
                    description: "Keep notes tidy, and select several to move, tag or delete them together."
                )

                WelcomeFeatureRow(
                    icon: "doc.text",
                    title: "Plain Markdown files",
                    description: "Every note is also saved in Documents as a Markdown file, next to a small copy of its audio."
                )

                WelcomeFeatureRow(
                    icon: "keyboard",
                    title: "Record from any app",
                    description: "Control-Shift-Space starts and stops a recording without opening the window."
                )
            }
            .padding(.horizontal, 40)
            .padding(.top, 32)

            Spacer()

            // Continue button
            Button {
                onContinue()
            } label: {
                Text("Continue")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.horizontal, 40)
            .padding(.bottom, 28)
            .accessibilityHint("Proceed to language selection")
        }
        .frame(width: 440, height: 560)
    }
}
