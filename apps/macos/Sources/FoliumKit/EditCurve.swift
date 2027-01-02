import Foundation

/// The curve in the panel of Edit.
extension EditModel {
    /// A point that the hand has taken, and where it was then.
    public struct Pulled: Sendable {
        let channel: Adjustments.Curves.Channel
        let index: Int
        let start: Adjustments.Curve.Point
        let page: Int
    }

    /// Takes the point that is near this place, or makes one. A new one lies on the line if that is near.
    /// Nothing is stored before it is let go.
    public func takePoint(_ channel: Adjustments.Curves.Channel, at place: Adjustments.Curve.Point, within reach: Int) -> Pulled? {
        guard state == .ready else { return nil }
        endNudge()
        let curve = values.curves[channel]
        if let index = curve.point(near: place, within: reach) {
            hand = .curve(channel)
            return Pulled(channel: channel, index: index, start: curve.shown[index], page: generation)
        }
        let line = Int((curve.brightness(Double(place.x) / 1000) * 1000).rounded())
        let new = Adjustments.Curve.Point(place.x, abs(line - place.y) <= reach ? line : place.y)
        guard let (more, index) = curve.adding(new) else { return nil }
        hand = .curve(channel)
        values.curves[channel] = more
        seeChanges()
        sketch()
        return Pulled(channel: channel, index: index, start: more.shown[index], page: generation)
    }

    /// Moves it by this much from where it was taken.
    public func pull(_ point: Pulled, right: Int, up: Int) {
        guard point.page == generation, hand == .curve(point.channel), state == .ready || state == .stopped else { return }
        let to = Adjustments.Curve.Point(point.start.x + right, point.start.y + up)
        let moved = values.curves[point.channel].moving(point.index, to: to)
        guard moved != values.curves[point.channel] else { return }
        values.curves[point.channel] = moved
        seeChanges()
        sketch()
    }

    public func letGo(_ point: Pulled) { letGo(on: point.page) }

    /// Takes a point away. An end goes back to its corner.
    public func removePoint(_ channel: Adjustments.Curves.Channel, _ index: Int) {
        change {
            let curve = $0.curves[channel]
            $0.curves[channel] = curve.canRemove(index) ? curve.removing(index)
                : curve.moving(index, to: index == 0 ? .init(0, 0) : .init(1000, 1000))
        }
    }

    public func removePoint(_ point: Pulled) {
        if point.page == generation { removePoint(point.channel, point.index) }
    }

    public func straighten(_ channel: Adjustments.Curves.Channel) {
        change { $0.curves[channel] = Adjustments.Curve() }
    }
}
