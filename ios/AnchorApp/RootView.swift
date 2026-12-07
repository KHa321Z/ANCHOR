import AnchorCore
import SwiftUI

/// Start screen: what this device supports, and a way into the AR session.
/// Screens S1 to S7 replace it in `IOS-10`.
struct RootView: View {
    private let support = DeviceSupport.current

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ANCHOR")
                        .font(.largeTitle.bold())
                    Text("State-aware AR guidance for laptop repair")
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 12) {
                    CapabilityRow(title: "World tracking (ARKit)", isAvailable: support.worldTracking)
                    CapabilityRow(title: "LiDAR scene depth", isAvailable: support.sceneDepth)
                    CapabilityRow(title: "People occlusion", isAvailable: support.personSegmentation)
                }

                NavigationLink {
                    ARSessionScreen()
                } label: {
                    Text("Start AR session")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!support.worldTracking)

                Spacer()

                Text("AnchorCore \(AnchorCoreInfo.version), app \(Self.appVersion)")
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

private struct CapabilityRow: View {
    let title: String
    let isAvailable: Bool

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: isAvailable ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(isAvailable ? Color.green : Color.red)
        }
    }
}
