import ARKit
import RealityKit
import SwiftUI

/// What the overlay shows about the running session. Updated twice a second on
/// the main queue; it never holds an ARFrame.
final class ARSessionStatus: ObservableObject {
    @Published var tracking = "starting"
    @Published var depthOn = false
    @Published var framesPerSecond = 0.0
}

/// A RealityKit ARView running world tracking, with scene depth when the device
/// supports it.
struct ARSessionView: UIViewRepresentable {
    let status: ARSessionStatus

    func makeCoordinator() -> Coordinator {
        Coordinator(status: status)
    }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        view.session.delegate = context.coordinator

        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            configuration.frameSemantics.insert(.sceneDepth)
        }
        view.session.run(configuration)
        return view
    }

    func updateUIView(_ uiView: ARView, context: Context) {}

    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) {
        uiView.session.pause()
    }

    final class Coordinator: NSObject, ARSessionDelegate {
        private let status: ARSessionStatus
        private var windowStart: TimeInterval?
        private var framesInWindow = 0

        init(status: ARSessionStatus) {
            self.status = status
        }

        func session(_ session: ARSession, didUpdate frame: ARFrame) {
            // Copy the few values the overlay needs and let the frame go:
            // never retain an ARFrame (AGENTS.md Section 7).
            let time = frame.timestamp
            guard let start = windowStart else {
                windowStart = time
                return
            }
            framesInWindow += 1
            let elapsed = time - start
            guard elapsed >= 0.5 else { return }

            let fps = Double(framesInWindow) / elapsed
            let tracking = Self.describe(frame.camera.trackingState)
            let depthOn = frame.sceneDepth != nil
            windowStart = time
            framesInWindow = 0

            DispatchQueue.main.async { [status] in
                status.tracking = tracking
                status.depthOn = depthOn
                status.framesPerSecond = fps
            }
        }

        func session(_ session: ARSession, didFailWithError error: Error) {
            let message = error.localizedDescription
            DispatchQueue.main.async { [status] in
                status.tracking = "failed: \(message)"
            }
        }

        private static func describe(_ state: ARCamera.TrackingState) -> String {
            switch state {
            case .notAvailable:
                return "not available"
            case .normal:
                return "normal"
            case .limited(let reason):
                switch reason {
                case .initializing: return "limited, initializing"
                case .excessiveMotion: return "limited, moving too fast"
                case .insufficientFeatures: return "limited, too few features"
                case .relocalizing: return "limited, relocalizing"
                @unknown default: return "limited"
                }
            }
        }
    }
}
