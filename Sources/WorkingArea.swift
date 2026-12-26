import CoreGraphics

struct WorkingArea: Codable {
    enum Edge: String, CaseIterable {
        case left, right, top, bottom
    }

    var left: CGFloat = 0
    var right: CGFloat = 0
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    subscript(edge: Edge) -> CGFloat {
        get {
            switch edge {
            case .left: left
            case .right: right
            case .top: top
            case .bottom: bottom
            }
        }
        set {
            switch edge {
            case .left: left = newValue
            case .right: right = newValue
            case .top: top = newValue
            case .bottom: bottom = newValue
            }
        }
    }

    func rect(in bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX + left, y: bounds.minY + bottom,
               width: bounds.width - left - right, height: bounds.height - top - bottom)
    }

    mutating func adjust(_ edge: Edge, by points: CGFloat, in bounds: CGRect) {
        let rect = rect(in: bounds)
        let horizontal = edge == .left || edge == .right
        let remaining = horizontal ? rect.width : rect.height
        let minimum = horizontal ? min(320, bounds.width) : min(240, bounds.height)
        self[edge] = max(0, min(self[edge] + points, self[edge] + remaining - minimum))
    }

    func fits(_ bounds: CGRect) -> Bool {
        let rect = rect(in: bounds)
        return Edge.allCases.allSatisfy { self[$0].isFinite && self[$0] >= 0 }
            && rect.width >= min(320, bounds.width) && rect.height >= min(240, bounds.height)
    }
}
