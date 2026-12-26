import SwiftUI
import ARKit
import WebKit

@main
struct SeriosApp: App {
    var body: some Scene {
        WindowGroup {
            VRScreen().ignoresSafeArea().statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
    }
}

struct VRScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> VRController { VRController() }
    func updateUIViewController(_ c: VRController, context: Context) {}
}

final class StereoView: UIView {
    override class var layerClass: AnyClass { CAReplicatorLayer.self }
}

final class VRController: UIViewController, ARSessionDelegate {
    let stereo = StereoView()
    let eye = UIView()
    let camera = UIImageView()
    let ar = ARSession()
    let context = CIContext()
    let dim = UIView()
    let panel = UIView()
    let window = UIView()
    let home = UIView()
    let dock = UIView()
    let grip = UIView()
    var buttons: [(view: UIView, run: () -> Void)] = []
    let skeleton = CAShapeLayer()
    let cursor = UIView()
    let modeButton = UIButton(type: .system)
    let hands = HandTracker()
    let web: WKWebView = {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        return WKWebView(frame: .zero, configuration: c)
    }()

    let size = CGSize(width: 480, height: 440)   // pencere + alt çubuk
    var center: simd_float3?
    var right = simd_float3(1, 0, 0)
    var width: Float = 1.1                       // metre
    var height: Float { width * Float(size.height / size.width) }
    var stereoOn = true
    var environment = 0
    var pinned: ARAnchor?
    let address = UILabel()
    let keyboard = UIView()
    var typed = ""
    var pageTyping = false
    var dwell: (point: CGPoint, time: Date, done: Bool)?
    let status = UILabel()

    enum Action { case none, move, content }
    var action = Action.none
    var start = CGPoint.zero
    var last = CGPoint.zero
    var scrolled = false
    var resize: (distance: CGFloat, width: Float)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.addSubview(stereo)
        stereo.addSubview(eye)
        eye.clipsToBounds = true
        dim.backgroundColor = UIColor(red: 0.02, green: 0.02, blue: 0.06, alpha: 1)
        dim.alpha = 0

        panel.layer.anchorPoint = .zero
        panel.bounds = CGRect(origin: .zero, size: size)
        panel.layer.position = .zero
        buildInterface()
        buildKeyboard()

        skeleton.fillColor = UIColor.cyan.withAlphaComponent(0.8).cgColor
        cursor.bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
        cursor.layer.cornerRadius = 8
        cursor.layer.borderWidth = 2
        cursor.layer.borderColor = UIColor.black.cgColor
        cursor.isHidden = true

        [camera, dim, panel].forEach { eye.addSubview($0) }
        eye.layer.addSublayer(skeleton)
        eye.addSubview(cursor)
        status.textColor = .white
        status.textAlignment = .center
        status.font = .boldSystemFont(ofSize: 13)
        status.backgroundColor = UIColor(white: 0, alpha: 0.6)
        status.isHidden = true
        eye.addSubview(status)

        modeButton.setTitle("Tek / Çift göz", for: .normal)
        modeButton.backgroundColor = UIColor(white: 0, alpha: 0.5)
        modeButton.addTarget(self, action: #selector(toggleMode), for: .touchUpInside)
        view.addSubview(modeButton)

        hands.onUpdate = { [weak self] in self?.handle($0) }
        hands.onClap = { [weak self] in self?.nextEnvironment() }
        camera.contentMode = .scaleAspectFill
        camera.clipsToBounds = true
        ar.delegate = self
    }

    func buildInterface() {
        let dark = UIColor(white: 0.11, alpha: 0.96)
        window.frame = CGRect(x: 0, y: 0, width: 480, height: 360)
        web.frame = window.bounds
        home.frame = window.bounds
        home.backgroundColor = dark
        window.backgroundColor = dark
        window.layer.cornerRadius = 20
        window.clipsToBounds = true
        window.addSubview(web)
        window.addSubview(home)
        panel.addSubview(window)

        // Kenar çubuğu
        let side = UIView(frame: CGRect(x: 0, y: 0, width: 110, height: 360))
        side.backgroundColor = UIColor(white: 0.08, alpha: 1)
        home.addSubview(side)
        side.addSubview(label("Serios", CGRect(x: 14, y: 16, width: 90, height: 26), 20))
        let selected = label("  Uygulamalar", CGRect(x: 6, y: 62, width: 98, height: 30), 12)
        selected.backgroundColor = .white
        selected.textColor = .black
        selected.layer.cornerRadius = 8
        selected.clipsToBounds = true
        side.addSubview(selected)
        home.addSubview(label("Uygulamalar", CGRect(x: 126, y: 14, width: 200, height: 24), 15))

        // Uygulama kutuları
        let apps: [(String, String, UIColor, () -> Void)] = [
            ("YouTube", "play.rectangle.fill", .systemRed, { self.open("https://www.youtube.com") }),
            ("Tarayıcı", "globe", .systemBlue, { self.open("https://www.google.com", bar: true) }),
            ("Twitch", "bubble.left.fill", .systemPurple, { self.open("https://m.twitch.tv") }),
            ("Haritalar", "map.fill", .systemGreen, { self.open("https://www.openstreetmap.org") }),
            ("Vikipedi", "book.fill", .systemGray, { self.open("https://tr.m.wikipedia.org") }),
            ("Sinema", "film.fill", .systemIndigo, { self.setEnvironment(2) }),
            ("Ortam", "mountain.2.fill", .systemTeal, { self.nextEnvironment() }),
            ("Büyüt", "plus.magnifyingglass", .systemOrange, { self.width = min(self.width + 0.2, 3) }),
            ("Küçült", "minus.magnifyingglass", .systemBrown, { self.width = max(self.width - 0.2, 0.5) })
        ]
        for (i, app) in apps.enumerated() {
            let tile = UIView(frame: CGRect(x: 126 + CGFloat(i % 3) * 116, y: 50 + CGFloat(i / 3) * 100,
                                            width: 106, height: 90))
            tile.backgroundColor = app.2
            tile.layer.cornerRadius = 12
            let icon = symbol(app.1, CGRect(x: 33, y: 14, width: 40, height: 38))
            let name = label(app.0, CGRect(x: 0, y: 62, width: 106, height: 20), 13)
            name.textAlignment = .center
            tile.addSubview(icon)
            tile.addSubview(name)
            home.addSubview(tile)
            buttons.append((tile, app.3))
        }

        // Yüzen alt çubuk
        dock.frame = CGRect(x: 40, y: 370, width: 400, height: 46)
        dock.backgroundColor = dark
        dock.layer.cornerRadius = 23
        panel.addSubview(dock)
        let clock = label("", CGRect(x: 18, y: 12, width: 60, height: 22), 14)
        dock.addSubview(clock)
        let format = DateFormatter()
        format.dateFormat = "HH:mm"
        clock.text = format.string(from: Date())
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            clock.text = format.string(from: Date())
        }
        let items: [(String, () -> Void)] = [
            ("square.grid.2x2.fill", { self.home.isHidden = false; self.keyboard.isHidden = true; self.address.isHidden = true; self.web.evaluateJavaScript(
                "document.querySelectorAll('video').forEach(v=>v.pause())") }),
            ("chevron.left", { self.web.goBack() }),
            ("play.rectangle.fill", { self.open("https://www.youtube.com") }),
            ("globe", { self.open("https://www.google.com", bar: true) }),
            ("mountain.2.fill", { self.nextEnvironment() }),
            ("scope", { if let c = self.ar.currentFrame?.camera { self.recenter(c) } })
        ]
        for (i, item) in items.enumerated() {
            let b = UIView(frame: CGRect(x: 90 + CGFloat(i) * 50, y: 4, width: 38, height: 38))
            b.backgroundColor = UIColor(white: 0.25, alpha: 1)
            b.layer.cornerRadius = 10
            b.addSubview(symbol(item.0, CGRect(x: 8, y: 8, width: 22, height: 22)))
            dock.addSubview(b)
            buttons.append((b, item.1))
        }

        grip.frame = CGRect(x: 180, y: 426, width: 120, height: 7)
        grip.backgroundColor = .white
        grip.layer.cornerRadius = 3.5
        panel.addSubview(grip)
    }

    func label(_ text: String, _ frame: CGRect, _ fontSize: CGFloat) -> UILabel {
        let l = UILabel(frame: frame)
        l.text = text
        l.textColor = .white
        l.font = .boldSystemFont(ofSize: fontSize)
        return l
    }

    func symbol(_ name: String, _ frame: CGRect) -> UIImageView {
        let v = UIImageView(image: UIImage(systemName: name))
        v.frame = frame
        v.contentMode = .scaleAspectFit
        v.tintColor = .white
        return v
    }

    @objc func toggleMode() {
        stereoOn.toggle()
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let b = view.bounds
        let w = stereoOn ? b.width / 2 : b.width
        stereo.frame = b
        eye.frame = CGRect(x: 0, y: 0, width: w, height: b.height)
        camera.frame = eye.bounds
        dim.frame = eye.bounds
        status.frame = CGRect(x: 10, y: 24, width: w - 20, height: 26)
        skeleton.frame = eye.bounds
        let r = stereo.layer as! CAReplicatorLayer
        r.instanceCount = stereoOn ? 2 : 1
        r.instanceTransform = CATransform3DMakeTranslation(w, 0, 0)
        modeButton.frame = CGRect(x: b.midX - 70, y: b.height - 44, width: 140, height: 30)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        let config = ARWorldTrackingConfiguration()
        config.isAutoFocusEnabled = true
        config.planeDetection = [.horizontal, .vertical]   // haritayı güçlendirir
        ar.run(config)
    }

    func open(_ link: String, bar: Bool = false) {
        guard let url = URL(string: link) else { return }
        home.isHidden = true
        keyboard.isHidden = true
        address.isHidden = !bar
        address.text = "  🔍 " + link
        web.frame = CGRect(x: 0, y: bar ? 36 : 0, width: 480, height: bar ? 324 : 360)
        web.load(URLRequest(url: url))
    }

    func buildKeyboard() {
        address.frame = CGRect(x: 0, y: 0, width: 480, height: 36)
        address.textColor = .white
        address.font = .systemFont(ofSize: 14)
        address.backgroundColor = UIColor(white: 0.2, alpha: 1)
        address.isHidden = true
        window.insertSubview(address, belowSubview: home)
        buttons.append((address, { self.showKeyboard(page: false) }))

        keyboard.frame = CGRect(x: 0, y: 176, width: 480, height: 184)
        keyboard.backgroundColor = UIColor(white: 0.08, alpha: 1)
        keyboard.isHidden = true
        window.addSubview(keyboard)
        let rows = [["q","w","e","r","t","y","u","ı","o","p","ğ","ü"],
                    ["a","s","d","f","g","h","j","k","l","ş","i"],
                    ["z","x","c","v","b","n","m","ö","ç",".","/"],
                    ["Sil", "Boşluk", ".com", "Tamam", "Kapat"]]
        for (r, row) in rows.enumerated() {
            let w = 476 / CGFloat(row.count)
            for (i, key) in row.enumerated() {
                let l = label(key, CGRect(x: 2 + CGFloat(i) * w + 2, y: 4 + CGFloat(r) * 45,
                                          width: w - 4, height: 40), 17)
                l.textAlignment = .center
                l.backgroundColor = UIColor(white: 0.28, alpha: 1)
                l.layer.cornerRadius = 7
                l.clipsToBounds = true
                keyboard.addSubview(l)
                buttons.append((l, { self.type(key) }))
            }
        }
    }

    func showKeyboard(page: Bool) {
        pageTyping = page
        typed = ""
        keyboard.isHidden = false
        if !page { address.text = "  Adres ya da arama yaz" }
    }

    func type(_ key: String) {
        if key == "Kapat" { keyboard.isHidden = true; return }
        if key == "Tamam" {
            keyboard.isHidden = true
            if pageTyping {
                web.evaluateJavaScript("""
                (function(){var e=document.activeElement;if(!e)return;
                if(e.form){e.form.requestSubmit()}else{e.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',keyCode:13,bubbles:true}))}})()
                """)
            } else if !typed.isEmpty {
                let q = typed.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                let isLink = typed.contains(".") && !typed.contains(" ")
                open(isLink ? "https://" + typed : "https://www.google.com/search?q=" + q, bar: true)
            }
            return
        }
        let text = key == "Boşluk" ? " " : key
        if pageTyping {
            let change = key == "Sil" ? "e.value.slice(0,-1)" : "e.value+'\(text)'"
            web.evaluateJavaScript("""
            (function(){var e=document.activeElement;if(!e||e.value===undefined)return;
            e.value=\(change);e.dispatchEvent(new Event('input',{bubbles:true}));})()
            """)
        } else {
            if key == "Sil" { _ = typed.popLast() } else { typed += text }
            address.text = "  " + typed
        }
    }

    func visible(_ v: UIView) -> Bool {
        var current: UIView? = v
        while let c = current, c !== panel {
            if c.isHidden { return false }
            current = c.superview
        }
        return true
    }

    func press(_ p: CGPoint) -> Bool {
        guard let b = buttons.last(where: {
            visible($0.view) && $0.view.convert($0.view.bounds, to: panel).contains(p)
        }) else { return false }
        b.run()
        return true
    }

    // İşaret parmağını 0,6 sn sabit tutunca basar
    func hover(_ hand: Hand) {
        guard hand.pointing, !hand.pinching, action == .none else {
            dwell = nil
            cursor.transform = .identity
            return
        }
        guard let d = dwell, hypot(d.point.x - hand.point.x, d.point.y - hand.point.y) < 22 else {
            dwell = (hand.point, Date(), false)
            cursor.transform = .identity
            return
        }
        if d.done { return }
        let t = Date().timeIntervalSince(d.time)
        let s = CGFloat(1 + min(t / 0.6, 1))
        cursor.transform = CGAffineTransform(scaleX: s, y: s)
        if t > 0.6 {
            dwell?.done = true
            cursor.transform = .identity
            click(d.point)
        }
    }

    // Pencerenin dünyadaki düzlemi: x sağ, y yüzey normali, z aşağı
    func plane(_ c: simd_float3) -> simd_float4x4 {
        let down = simd_float3(0, -1, 0)
        let normal = simd_cross(down, right)
        return simd_float4x4(simd_float4(right, 0), simd_float4(normal, 0),
                             simd_float4(down, 0), simd_float4(c, 1))
    }

    func recenter(_ cam: ARCamera) {
        let t = cam.transform
        let position = simd_float3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        var forward = -simd_float3(t.columns.2.x, t.columns.2.y, t.columns.2.z)
        forward.y = 0
        forward = simd_normalize(forward)
        right = simd_normalize(simd_cross(forward, simd_float3(0, 1, 0)))
        center = position + forward * 1.3
        pin()
    }

    // ARKit haritayı düzelttikçe pencere de çapayla birlikte düzelir
    func pin() {
        guard let c = center else { return }
        if let old = pinned { ar.remove(anchor: old) }
        var t = matrix_identity_float4x4
        t.columns.3 = simd_float4(c, 1)
        let anchor = ARAnchor(name: "window", transform: t)
        pinned = anchor
        ar.add(anchor: anchor)
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        guard action != .move,
              let a = anchors.first(where: { $0.identifier == pinned?.identifier }) else { return }
        let p = a.transform.columns.3
        center = simd_float3(p.x, p.y, p.z)
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState cam: ARCamera) {
        var text: String?
        switch cam.trackingState {
        case .normal: text = nil
        case .notAvailable: text = "Takip yok"
        case .limited(.excessiveMotion): text = "Daha yavaş hareket et"
        case .limited(.insufficientFeatures): text = "Daha aydınlık, detaylı bir yere bak"
        case .limited(.relocalizing): text = "Konum yeniden bulunuyor…"
        case .limited: text = "Takip başlıyor, etrafa bak"
        }
        status.text = text
        status.isHidden = text == nil
    }

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        hands.process(frame, viewport: eye.bounds.size)
        // Kamerayı düz görüntü olarak çiz: iki göze de kopyalanır
        let image = CIImage(cvPixelBuffer: frame.capturedImage)
            .transformed(by: CGAffineTransform(scaleX: 0.6, y: 0.6))
        if let cg = context.createCGImage(image, from: image.extent) {
            camera.image = UIImage(cgImage: cg)
        }
        guard case .normal = frame.camera.trackingState else { return }
        if center == nil { recenter(frame.camera) }
        guard let c = center else { return }

        let x = right * (width / 2)
        let y = simd_float3(0, height / 2, 0)
        let world = [c - x + y, c + x + y, c + x - y, c - x - y]
        let view = frame.camera.transform.inverse
        if world.contains(where: { (view * simd_float4($0, 1)).z > -0.1 }) {
            panel.isHidden = true
            return
        }
        panel.isHidden = false
        let p = world.map {
            frame.camera.projectPoint($0, orientation: .landscapeRight, viewportSize: eye.bounds.size)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.layer.transform = quad(p)
        CATransaction.commit()
    }

    // Dikdörtgeni ekrandaki dört köşeye oturtan perspektif dönüşümü
    func quad(_ p: [CGPoint]) -> CATransform3D {
        let dx1 = p[1].x - p[2].x, dx2 = p[3].x - p[2].x, dx3 = p[0].x - p[1].x + p[2].x - p[3].x
        let dy1 = p[1].y - p[2].y, dy2 = p[3].y - p[2].y, dy3 = p[0].y - p[1].y + p[2].y - p[3].y
        let den = dx1 * dy2 - dx2 * dy1
        if abs(den) < 0.0001 { return panel.layer.transform }
        let g = (dx3 * dy2 - dx2 * dy3) / den
        let h = (dx1 * dy3 - dx3 * dy1) / den
        var m = CATransform3DIdentity
        m.m11 = (p[1].x - p[0].x + g * p[1].x) / size.width
        m.m12 = (p[1].y - p[0].y + g * p[1].y) / size.width
        m.m14 = g / size.width
        m.m21 = (p[3].x - p[0].x + h * p[3].x) / size.height
        m.m22 = (p[3].y - p[0].y + h * p[3].y) / size.height
        m.m24 = h / size.height
        m.m41 = p[0].x
        m.m42 = p[0].y
        return m
    }

    // Ekran noktasını pencere içi piksele çevirir
    func local(_ point: CGPoint) -> CGPoint? {
        guard let c = center, !panel.isHidden, let cam = ar.currentFrame?.camera,
              let hit = cam.unprojectPoint(point, ontoPlane: plane(c), orientation: .landscapeRight,
                                           viewportSize: eye.bounds.size) else { return nil }
        let d = hit - c
        let u = CGFloat(simd_dot(d, right) / width) + 0.5
        let v = CGFloat(-d.y / height) + 0.5
        return CGPoint(x: u * size.width, y: v * size.height)
    }

    func handle(_ list: [Hand]) {
        draw(list)
        guard let hand = list.first else {
            cursor.isHidden = true
            if action == .move { pin() }
            action = .none
            resize = nil
            return
        }
        cursor.isHidden = false
        cursor.center = hand.point
        cursor.backgroundColor = hand.pinching ? .systemGreen : .white

        // İki elle çimdik: boyutlandır
        if list.count == 2 && list[0].pinching && list[1].pinching {
            let d = max(hypot(list[0].point.x - list[1].point.x, list[0].point.y - list[1].point.y), 1)
            if let r = resize {
                width = min(max(r.width * Float(d / r.distance), 0.5), 3)
            } else {
                resize = (d, width)
            }
            action = .none
            return
        }
        resize = nil

        if hand.began, let p = local(hand.point),
           CGRect(origin: .zero, size: size).contains(p) {
            start = hand.point
            last = hand.point
            scrolled = false
            if press(p) {
                action = .none
            } else if p.y > 416 {
                action = .move
            } else if p.y < 360 && home.isHidden && (keyboard.isHidden || p.y < keyboard.frame.minY) {
                action = .content
            }
        }

        hover(hand)
        if action == .move && hand.pinching { move(to: hand.point) }
        if action == .content && hand.pinching {
            if hypot(hand.point.x - start.x, hand.point.y - start.y) > 18 { scrolled = true }
            if scrolled, let a = local(last), let b = local(hand.point) {
                web.evaluateJavaScript("window.scrollBy(0,\((a.y - b.y) * 1.8))")
            }
            last = hand.point
        }
        if !hand.pinching {
            if action == .content && !scrolled { click(start) }
            if action == .move { pin() }
            action = .none
        }
    }

    func click(_ point: CGPoint) {
        guard let p = local(point), CGRect(origin: .zero, size: size).contains(p) else { return }
        if press(p) { return }
        guard home.isHidden, p.y < 360, keyboard.isHidden || p.y < keyboard.frame.minY else { return }
        web.evaluateJavaScript("""
        (function(){var e=document.elementFromPoint(\(p.x),\(p.y - web.frame.minY));
        if(!e)return false;var t=e.closest('a,button,input,textarea,[role=button]')||e;t.click();
        if(t.matches('input,textarea')){t.focus();return true}return false})()
        """) { result, _ in
            if result as? Bool == true { self.showKeyboard(page: true) }
        }
    }

    // Pencereyi aynı uzaklıkta tutarak elin gösterdiği yere taşır
    func move(to point: CGPoint) {
        guard let c = center, let cam = ar.currentFrame?.camera else { return }
        let t = cam.transform
        let position = simd_float3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        var facing = t
        facing = simd_float4x4(t.columns.0, t.columns.2, -t.columns.1, simd_float4(c, 1))
        guard let hit = cam.unprojectPoint(point, ontoPlane: facing, orientation: .landscapeRight,
                                           viewportSize: eye.bounds.size) else { return }
        // tutma çubuğu altta olduğu için merkez yarım boy yukarıda
        let target = hit + simd_float3(0, height * 0.48, 0)
        let distance = simd_distance(position, c)
        let new = position + simd_normalize(target - position) * distance
        center = simd_mix(c, new, simd_float3(repeating: 0.4))
        var away = new - position
        away.y = 0
        right = simd_normalize(simd_cross(simd_normalize(away), simd_float3(0, 1, 0)))
    }

    func draw(_ list: [Hand]) {
        let path = UIBezierPath()
        for j in list.flatMap({ $0.joints }) {
            path.append(UIBezierPath(ovalIn: CGRect(x: j.x - 3, y: j.y - 3, width: 6, height: 6)))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        skeleton.path = path.cgPath
        CATransaction.commit()
    }

    func nextEnvironment() { setEnvironment((environment + 1) % 3) }

    func setEnvironment(_ value: Int) {
        environment = value
        UIView.animate(withDuration: 0.4) {
            self.dim.alpha = [0, 0.65, 1][self.environment]
        }
    }
}
