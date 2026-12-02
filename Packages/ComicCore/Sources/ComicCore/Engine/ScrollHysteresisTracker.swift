import Foundation

// MARK: - UX-04 Scroll Hysteresis State Machine (Anti-Jitter Dynamic Chrome)

public struct ScrollHysteresisTracker: Sendable, Equatable {
    public let topRestZone: Double
    public let hideDeltaThreshold: Double
    public let showDeltaThreshold: Double

    public private(set) var isChromeVisible: Bool = true
    private var lastOffset: Double = 0
    private var anchorOffset: Double = 0
    private var movingDown: Bool = false

    public init(
        topRestZone: Double = 44,
        hideDeltaThreshold: Double = 28,
        showDeltaThreshold: Double = 18
    ) {
        self.topRestZone = topRestZone
        self.hideDeltaThreshold = hideDeltaThreshold
        self.showDeltaThreshold = showDeltaThreshold
    }

    @discardableResult
    public mutating func update(offsetY: Double) -> Bool {
        if offsetY <= topRestZone {
            isChromeVisible = true
            lastOffset = offsetY
            anchorOffset = offsetY
            movingDown = false
            return isChromeVisible
        }

        let delta = offsetY - lastOffset
        if delta > 0.5 {
            if !movingDown {
                movingDown = true
                anchorOffset = lastOffset
            }
            if offsetY - anchorOffset >= hideDeltaThreshold {
                isChromeVisible = false
            }
        } else if delta < -0.5 {
            if movingDown {
                movingDown = false
                anchorOffset = lastOffset
            }
            if anchorOffset - offsetY >= showDeltaThreshold {
                isChromeVisible = true
            }
        }

        lastOffset = offsetY
        return isChromeVisible
    }

    public mutating func reset() {
        isChromeVisible = true
        lastOffset = 0
        anchorOffset = 0
        movingDown = false
    }
}
