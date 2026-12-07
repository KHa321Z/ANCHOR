import SwiftUI

/// The live camera with world tracking and, where the device has LiDAR, scene
/// depth. The frame pump, debug overlay and widgets are added by `IOS-02`,
/// `IOS-04` and `IOS-08`.
struct ARSessionScreen: View {
    @StateObject private var status = ARSessionStatus()

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ARSessionView(status: status)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 4) {
                Text("Tracking: \(status.tracking)")
                Text("Depth: \(status.depthOn ? "on" : "off")")
                Text(String(format: "%.0f fps", status.framesPerSecond))
            }
            .font(.footnote.monospaced())
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
            .padding()
        }
        .navigationTitle("AR session")
        .navigationBarTitleDisplayMode(.inline)
    }
}
