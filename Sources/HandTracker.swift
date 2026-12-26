import ARKit
import MediaPipeTasksVision
import CoreImage

struct Hand {
    var point: CGPoint
    var ratio: CGFloat
    var palm: CGPoint
    var joints: [CGPoint]
    var pointing = false
    var pinching = false
    var began = false
}

/// One Euro filtresi: yavaşken titremez, hızlıyken gecikmez.
struct OneEuro {
    var value: CGPoint?
    var speed: CGFloat = 0
    var time = 0.0

    mutating func filter(_ p: CGPoint, _ now: Double) -> CGPoint {
        guard let v = value, now > time else {
            value = p
            time = now
            return p
        }
        let dt = CGFloat(now - time)
        time = now
        func alpha(_ cutoff: CGFloat) -> CGFloat { 1 / (1 + 1 / (2 * .pi * cutoff * dt)) }
        speed += alpha(1) * (hypot(p.x - v.x, p.y - v.y) / dt - speed)
        let a = alpha(1.2 + 0.012 * speed)
        let out = CGPoint(x: v.x + a * (p.x - v.x), y: v.y + a * (p.y - v.y))
        value = out
        return out
    }
}

final class HandTracker {
    var onUpdate: (([Hand]) -> Void)?
    var onClap: (() -> Void)?

    private let queue = DispatchQueue(label: "hands", qos: .userInteractive)
    private let context = CIContext()
    private lazy var model: HandLandmarker? = {
        guard let path = Bundle.main.path(forResource: "hand_landmarker", ofType: "task") else { return nil }
        let o = HandLandmarkerOptions()
        o.baseOptions.modelAssetPath = path
        o.runningMode = .video
        o.numHands = 2
        o.minHandDetectionConfidence = 0.5
        o.minTrackingConfidence = 0.5
        return try? HandLandmarker(options: o)
    }()
    private var busy = false
    private var tracks: [(hand: Hand, filter: OneEuro)] = []
    private var apartTime = 0.0
    private var clapTime = 0.0
    private var misses = 0

    func process(_ frame: ARFrame, viewport: CGSize) {
        if busy { return }
        busy = true
        let image = frame.capturedImage
        let time = frame.timestamp
        let display = frame.displayTransform(for: .landscapeRight, viewportSize: viewport)

        queue.async {
            var found: [Hand] = []
            let small = CIImage(cvPixelBuffer: image)
                .transformed(by: CGAffineTransform(scaleX: 1.0 / 3, y: 1.0 / 3))   // hız için küçült
            if let cg = self.context.createCGImage(small, from: small.extent),
               let input = try? MPImage(uiImage: UIImage(cgImage: cg)),
               let result = try? self.model?.detect(videoFrame: input, timestampInMilliseconds: Int(time * 1000)) {
                for (marks, world) in zip(result.landmarks, result.worldLandmarks) {
                    let p = marks.map { m -> CGPoint in
                        let q = CGPoint(x: CGFloat(m.x), y: CGFloat(m.y)).applying(display)
                        return CGPoint(x: q.x * viewport.width, y: q.y * viewport.height)
                    }
                    // Çimdik 3D ölçülür: el yan dursa da doğru çalışır
                    func d(_ a: Int, _ b: Int) -> Float {
                        simd_distance(simd_float3(world[a].x, world[a].y, world[a].z),
                                      simd_float3(world[b].x, world[b].y, world[b].z))
                    }
                    // Sadece işaret parmağı açıksa imleç parmak ucudur
                    let point = d(0, 8) > d(0, 6) * 1.15 && d(0, 12) < d(0, 10) * 1.1
                        && d(0, 16) < d(0, 14) * 1.1
                    found.append(Hand(point: point ? p[8] : CGPoint(x: (p[4].x + p[8].x) / 2, y: (p[4].y + p[8].y) / 2),
                                      ratio: CGFloat(d(4, 8) / max(d(0, 9), 0.01)),
                                      palm: CGPoint(x: (p[0].x + p[9].x) / 2, y: (p[0].y + p[9].y) / 2),
                                      joints: p, pointing: point))
                }
            }
            DispatchQueue.main.async {
                self.busy = false
                self.report(found, time, viewport.width)
            }
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func report(_ found: [Hand], _ time: Double, _ width: CGFloat) {
        if found.count == 2 {
            let d = distance(found[0].palm, found[1].palm)
            if d > width * 0.35 { apartTime = time }
            if d < width * 0.18 && time - apartTime < 0.5 && time - clapTime > 1.5 {
                clapTime = time
                apartTime = 0
                onClap?()
            }
        }
        if found.isEmpty {
            misses += 1
            if misses > 6 {
                tracks = []
                onUpdate?([])
            }
            return
        }
        misses = 0
        var old = tracks
        var next: [(hand: Hand, filter: OneEuro)] = []
        for var h in found {
            var filter = OneEuro()
            var was = false
            // önceki karedeki en yakın el ile eşleştir
            if let i = old.indices.min(by: { distance(old[$0].hand.palm, h.palm) < distance(old[$1].hand.palm, h.palm) }),
               distance(old[i].hand.palm, h.palm) < width * 0.3 {
                filter = old[i].filter
                was = old[i].hand.pinching
                old.remove(at: i)
            }
            h.pinching = h.ratio < (was ? 0.55 : 0.32)
            h.began = h.pinching && !was
            h.point = filter.filter(h.point, time)
            next.append((h, filter))
        }
        // ilk sıradaki el (ana imleç) sabit kalsın
        if let main = tracks.first?.hand.palm {
            next.sort { distance($0.hand.palm, main) < distance($1.hand.palm, main) }
        }
        tracks = next
        onUpdate?(next.map { $0.hand })
    }
}
