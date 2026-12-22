import Foundation

/// ByteTrack's motion model: a constant-velocity Kalman filter over a box's centre, aspect ratio
/// (width over height) and height, with one update as the unit of time.
///
/// The published filter has one 8 x 8 covariance. Its noise is diagonal and its motion links each
/// quantity only to its own velocity, so the four quantities never mix, and it equals the four
/// two-state filters here.
struct MotionModel: Equatable, Sendable {
    /// One quantity and its velocity, with their covariance.
    private struct Axis: Equatable, Sendable {
        var value: Double
        var velocity = 0.0
        var varValue: Double
        var covariance = 0.0
        var varVelocity: Double

        init(_ value: Double, deviation: Double, velocityDeviation: Double) {
            self.value = value
            varValue = deviation * deviation
            varVelocity = velocityDeviation * velocityDeviation
        }

        mutating func predict(deviation: Double, velocityDeviation: Double) {
            value += velocity
            varValue += 2 * covariance + varVelocity + deviation * deviation
            covariance += varVelocity
            varVelocity += velocityDeviation * velocityDeviation
        }

        mutating func update(_ measured: Double, deviation: Double) {
            let total = varValue + deviation * deviation
            let gain = varValue / total
            let velocityGain = covariance / total
            let error = measured - value
            value += gain * error
            velocity += velocityGain * error
            varVelocity -= velocityGain * covariance
            covariance -= gain * covariance
            varValue -= gain * varValue
        }
    }

    /// The published filter's standard deviations. They are part of the method and scale with the
    /// box, so they are not settings. Those of the centre and height are shares of the height.
    private enum Noise {
        static let position = 1.0 / 20
        static let velocity = 1.0 / 160
        static let aspect = 1e-2
        static let aspectVelocity = 1e-5
        static let measuredAspect = 1e-1
        /// A new track knows its position less well, and its velocity not at all.
        static let newPosition = 2.0
        static let newVelocity = 10.0
    }

    private var x: Axis
    private var y: Axis
    private var aspect: Axis
    private var height: Axis

    init(_ box: Tracker.Box) {
        let h = box.y2 - box.y1
        let position = Noise.newPosition * Noise.position * h
        let velocity = Noise.newVelocity * Noise.velocity * h
        x = Axis((box.x1 + box.x2) / 2, deviation: position, velocityDeviation: velocity)
        y = Axis((box.y1 + box.y2) / 2, deviation: position, velocityDeviation: velocity)
        aspect = Axis((box.x2 - box.x1) / h, deviation: Noise.aspect, velocityDeviation: Noise.aspectVelocity)
        height = Axis(h, deviation: position, velocityDeviation: velocity)
    }

    var box: Tracker.Box {
        let halfWidth = aspect.value * height.value / 2
        let halfHeight = height.value / 2
        return Tracker.Box(
            x1: x.value - halfWidth, y1: y.value - halfHeight, x2: x.value + halfWidth, y2: y.value + halfHeight)
    }

    var velocity: (x: Double, y: Double) { (x.velocity, y.velocity) }

    /// Moves the box on by one update. A hidden track's height stops changing, so that its box
    /// does not shrink or grow away while nothing corrects it. Nor may the height reach zero, which
    /// the published filter allows when an object leaves the frame fast and its box is cut short.
    mutating func predict(hidden: Bool) {
        if hidden || height.value + height.velocity <= 0 { height.velocity = 0 }
        let position = Noise.position * height.value
        let velocity = Noise.velocity * height.value
        x.predict(deviation: position, velocityDeviation: velocity)
        y.predict(deviation: position, velocityDeviation: velocity)
        aspect.predict(deviation: Noise.aspect, velocityDeviation: Noise.aspectVelocity)
        height.predict(deviation: position, velocityDeviation: velocity)
    }

    mutating func update(_ box: Tracker.Box) {
        let h = box.y2 - box.y1
        let position = Noise.position * height.value
        x.update((box.x1 + box.x2) / 2, deviation: position)
        y.update((box.y1 + box.y2) / 2, deviation: position)
        aspect.update((box.x2 - box.x1) / h, deviation: Noise.measuredAspect)
        height.update(h, deviation: position)
    }
}
