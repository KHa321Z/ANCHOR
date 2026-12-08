import ARKit

/// What this device can do, read from ARKit.
struct DeviceSupport {
    let worldTracking: Bool
    let sceneDepth: Bool
    let personSegmentation: Bool

    static var current: DeviceSupport {
        DeviceSupport(
            worldTracking: ARWorldTrackingConfiguration.isSupported,
            sceneDepth: ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth),
            personSegmentation: ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth)
        )
    }
}
