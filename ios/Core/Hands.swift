// What fingers mean. No UIKit in here, so every gesture is tested without a phone.
//   Touch:    tap = click there. Swipe = scroll. Hold, then move = drag. Hold and let go = right click.
//             Two fingers move and zoom the picture, a tap with two is a right click.
//   Trackpad: one finger moves the pointer, also after it rested. Tap = click where it is. Tap, then touch again and move = drag.
//             Hold and let go, or a tap with two = right click. Two fingers scroll, or zoom when they spread.
import Foundation

struct Spot: Equatable { var x = 0.0, y = 0.0
    static func - (a: Spot, b: Spot) -> Spot { Spot(x: a.x - b.x, y: a.y - b.y) }
    var length: Double { (x * x + y * y).squareRoot() }
}

enum Act: Equatable {
    case click(button: Int, at: Spot?)
    case down(at: Spot?), drag(to: Spot), up(at: Spot?)
    case glide(Double, Double)
    case wheel(Int, Int)
    case pan(Double, Double), zoom(Double, at: Spot)
    case held                                       // a light tap to feel: now it drags or right clicks
}

final class Hands {
    enum Mode: String { case touch, trackpad }
    var mode = Mode.touch
    /// The pointer's and the wheel's speed, 1 is as made. Minus turns the wheel around.
    var speedUp = 1.0, wheelUp = 1.0
    private enum Doing { case nothing, waiting, moving, held, dragging, two, twoMoving, twoScrolling, over }
    private var doing = Doing.nothing
    private var fingers: [Int: Spot] = [:]
    private var start = Spot(), startAt = 0.0, last = Spot(), lastAt = 0.0
    private var spread = 0.0, middle = Spot(), spreadAtStart = 0.0, middleAtStart = Spot()
    private var tapAt = -10.0, tapPlace = Spot(), second = false
    private var restX = 0.0, restY = 0.0, speed = Spot(), coasting = false
    private let hold = 0.4, slack = 10.0

    private func measure() { let p = Array(fingers.values.prefix(2)); guard p.count == 2 else { return }
        middle = Spot(x: (p[0].x + p[1].x) / 2, y: (p[0].y + p[1].y) / 2); spread = max(20, (p[0] - p[1]).length) }

    func down(_ id: Int, _ p: Spot, _ t: Double) -> [Act] {
        coasting = false
        fingers[id] = p
        if fingers.count == 1 {
            doing = .waiting; start = p; startAt = t; last = p; lastAt = t; speed = Spot(); restX = 0; restY = 0
            second = t - tapAt < 0.35 && (mode == .trackpad || (p - tapPlace).length < 30)
            return []
        }
        let was = doing
        measure(); spreadAtStart = spread; middleAtStart = middle; last = middle; lastAt = t
        doing = fingers.count == 2 && (was == .waiting || was == .moving) ? .two : .over
        if was == .waiting || was == .moving { if fingers.count == 2 { startAt = t } }
        return was == .dragging ? [.up(at: mode == .touch ? start : nil)] : []
    }

    func move(_ id: Int, _ p: Spot, _ t: Double) -> [Act] {
        guard fingers[id] != nil else { return [] }
        let before = fingers[id]!
        fingers[id] = p
        switch doing {
        case .waiting:
            // A quick touch that slips a little is still a tap. After a moment the trackpad follows the smallest move.
            guard (p - start).length > (mode == .trackpad && !second && t - startAt > 0.12 ? 1.5 : slack) else { return [] }
            if mode == .trackpad && second { doing = .dragging; last = p; lastAt = t; return [.down(at: nil)] }
            doing = .moving; last = p; lastAt = t
            return mode == .trackpad ? [glide(p - start)] : []           // nothing of the way gets lost
        case .moving:
            let d = p - before, dt = max(0.001, t - lastAt); lastAt = t
            if mode == .trackpad { let k = gain(d.length / dt); return [.glide(d.x * k, d.y * k)] }
            speed = Spot(x: speed.x * 0.6 + d.x / dt * 0.4, y: speed.y * 0.6 + d.y / dt * 0.4)
            return wheel(d.x, d.y)
        case .held:
            guard (p - start).length > (mode == .trackpad ? 1.5 : 6) else { return [] }
            lastAt = t
            defer { start = p }
            if mode == .trackpad { doing = .moving; return [glide(p - start)] }
            doing = .dragging
            return [.down(at: start), .drag(to: p)]
        case .dragging:
            if mode == .touch { start = p; return [.drag(to: p)] }
            let d = p - before, k = gain(d.length / max(0.001, t - lastAt)); lastAt = t
            return [.glide(d.x * k, d.y * k)]
        case .two, .twoMoving, .twoScrolling:
            let m = middle, s = spread, dt = max(0.001, t - lastAt)
            measure()
            if doing == .two {
                let moved = (middle - middleAtStart).length, spreads = abs(spread / spreadAtStart - 1)
                if spreads > 0.1 { doing = .twoMoving } else if moved > slack { doing = mode == .touch ? .twoMoving : .twoScrolling } else { return [] }
                lastAt = t
                return []
            }
            let d = middle - m
            if doing == .twoScrolling {
                lastAt = t
                speed = Spot(x: speed.x * 0.6 + d.x / dt * 0.4, y: speed.y * 0.6 + d.y / dt * 0.4)
                return wheel(d.x, d.y)
            }
            return [.pan(d.x, d.y), .zoom(spread / s, at: middle)]
        case .nothing, .over: return []
        }
    }

    func up(_ id: Int, _ p: Spot, _ t: Double) -> [Act] {
        guard fingers.removeValue(forKey: id) != nil else { return [] }
        switch doing {
        case .waiting:
            doing = .nothing
            // The second tap of a double click goes where the first went: Windows allows only a few points between them.
            let at = second && mode == .touch ? tapPlace : start
            tapAt = t; tapPlace = at
            return [.click(button: 0, at: mode == .touch ? at : nil)]
        case .held:
            doing = .nothing
            return [.click(button: 1, at: mode == .touch ? start : nil)]
        case .dragging:
            doing = .nothing
            return [.up(at: mode == .touch ? p : nil)]
        case .two:
            doing = fingers.isEmpty ? .nothing : .over
            return t - startAt < 0.35 ? [.click(button: 1, at: mode == .touch ? middleAtStart : nil)] : []
        case .moving, .twoScrolling:
            if (doing == .twoScrolling || mode == .touch), t - lastAt < 0.06, speed.length > 250 { coasting = true; lastAt = t }
            doing = fingers.isEmpty ? .nothing : .over
            return []
        default:
            doing = fingers.isEmpty ? .nothing : .over
            return []
        }
    }

    func cancel() -> [Act] {
        let was = doing
        fingers = [:]; doing = .nothing; coasting = false
        return was == .dragging ? [.up(at: mode == .touch ? start : nil)] : []
    }

    /// Called for every picture of the phone's screen: notices a finger that holds still, and lets scrolling run out.
    func tick(_ t: Double) -> [Act] {
        if doing == .waiting, t - startAt >= hold { doing = .held; return [.held] }
        guard coasting else { return [] }
        let dt = min(0.05, t - lastAt); lastAt = t
        let a = wheel(speed.x * dt, speed.y * dt), k = pow(0.12, dt)
        speed = Spot(x: speed.x * k, y: speed.y * k)
        if speed.length < 30 { coasting = false }
        return a
    }

    private func glide(_ d: Spot) -> Act { .glide(d.x * speedUp, d.y * speedUp) }
    private func gain(_ speed: Double) -> Double { min(3.2, 1.0 + speed / 450) * speedUp }
    private func wheel(_ dx: Double, _ dy: Double) -> [Act] {
        restX -= dx * 3 * wheelUp; restY += dy * 3 * wheelUp
        let x = Int(restX / 10) * 10, y = Int(restY / 10) * 10
        restX -= Double(x); restY -= Double(y)
        return x == 0 && y == 0 ? [] : [.wheel(x, y)]
    }
}

/// Where the PC's picture is on the phone's screen: fitted, zoomed, moved.
struct Viewport: Equatable {
    var width = 1.0, height = 1.0                   // the free part of the phone's screen
    var pictureWidth = 1920.0, pictureHeight = 1080.0
    private(set) var zoom = 1.0
    private(set) var x = 0.0, y = 0.0                // the picture's top left corner
    static let most = 8.0

    var fit: Double { min(width / pictureWidth, height / pictureHeight) }
    var scale: Double { fit * zoom }
    var size: (width: Double, height: Double) { (pictureWidth * scale, pictureHeight * scale) }

    mutating func settle() {
        zoom = max(1, min(Viewport.most, zoom))
        let s = size
        x = s.width <= width ? (width - s.width) / 2 : max(width - s.width, min(0, x))
        y = s.height <= height ? (height - s.height) / 2 : max(height - s.height, min(0, y))
    }
    mutating func resize(_ w: Double, _ h: Double) {
        guard w > 0, h > 0, w != width || h != height else { return }
        let c = (x: (width / 2 - x) / scale, y: (height / 2 - y) / scale)   // what is in the middle stays there
        width = w; height = h
        x = w / 2 - c.x * scale; y = h / 2 - c.y * scale
        settle()
    }
    mutating func picture(_ w: Double, _ h: Double) { guard w > 0, h > 0, w != pictureWidth || h != pictureHeight else { return }; pictureWidth = w; pictureHeight = h; zoom = 1; settle() }
    mutating func pan(_ dx: Double, _ dy: Double) { x += dx; y += dy; settle() }
    mutating func zoom(_ by: Double, at p: Spot) {
        let was = scale
        zoom = max(1, min(Viewport.most, zoom * by))
        x = p.x - (p.x - x) * scale / was; y = p.y - (p.y - y) * scale / was
        settle()
    }
    /// 0 to 65535 each way, for the PC.
    func onPicture(_ p: Spot) -> (x: Int, y: Int) {
        func k(_ v: Double, _ n: Double) -> Int { Int((max(0, min(1, v / n)) * 65535).rounded()) }
        return (k(p.x - x, size.width), k(p.y - y, size.height))
    }
    func onScreen(pointX: Double, pointY: Double) -> Spot { Spot(x: x + pointX * scale, y: y + pointY * scale) }
    /// Keeps the pointer in sight, a fifth of the screen from its edges.
    mutating func follow(pointX: Double, pointY: Double) {
        let p = onScreen(pointX: pointX, pointY: pointY), mx = width / 5, my = height / 5
        let dx = p.x < mx ? mx - p.x : p.x > width - mx ? width - mx - p.x : 0
        let dy = p.y < my ? my - p.y : p.y > height - my ? height - my - p.y : 0
        if dx != 0 || dy != 0 { pan(dx, dy) }
    }
}
