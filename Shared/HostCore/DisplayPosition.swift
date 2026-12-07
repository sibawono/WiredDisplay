import CoreGraphics
import Foundation

/// Quick placement of the WiredDisplay virtual screen relative to the Mac's
/// main display when running in Extended Display mode.
public enum DisplayPosition: String, CaseIterable, Sendable, Equatable {
    case left
    case right
    case above
    case below

    public var title: String {
        switch self {
        case .left:  return "Left"
        case .right: return "Right"
        case .above: return "Above"
        case .below: return "Below"
        }
    }

    public var symbol: String {
        switch self {
        case .left:  return "rectangle.lefthalf.inset.filled"
        case .right: return "rectangle.righthalf.inset.filled"
        case .above: return "rectangle.tophalf.inset.filled"
        case .below: return "rectangle.bottomhalf.inset.filled"
        }
    }

    /// Computes the CoreGraphics origin `(x, y)` for a display of `displaySize`
    /// placed adjacent to `mainBounds` (centered along the shared edge).
    public func origin(for displaySize: CGSize, relativeTo mainBounds: CGRect) -> CGPoint {
        switch self {
        case .left:
            return CGPoint(
                x: (mainBounds.minX - displaySize.width).rounded(),
                y: (mainBounds.midY - displaySize.height / 2).rounded()
            )
        case .right:
            return CGPoint(
                x: mainBounds.maxX.rounded(),
                y: (mainBounds.midY - displaySize.height / 2).rounded()
            )
        case .above:
            return CGPoint(
                x: (mainBounds.midX - displaySize.width / 2).rounded(),
                y: (mainBounds.minY - displaySize.height).rounded()
            )
        case .below:
            return CGPoint(
                x: (mainBounds.midX - displaySize.width / 2).rounded(),
                y: mainBounds.maxY.rounded()
            )
        }
    }

    /// Infers which side of `mainBounds` a display currently sits on.
    public static func infer(displayBounds: CGRect, relativeTo mainBounds: CGRect) -> DisplayPosition {
        let dx = displayBounds.midX - mainBounds.midX
        let dy = displayBounds.midY - mainBounds.midY
        if abs(dx) >= abs(dy) {
            return dx < 0 ? .left : .right
        }
        return dy < 0 ? .above : .below
    }
}
