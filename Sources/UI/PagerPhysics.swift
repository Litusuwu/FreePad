import AppKit
import QuartzCore

/// Paginador con física propia, movido por CADisplayLink a la frecuencia de la pantalla (120 Hz con ProMotion).
/// - Mientras los dedos están en el trackpad sigue el gesto 1:1 (con rebote en los extremos).
///   La posición se pinta en cada fotograma del display link (120 Hz), no en cada evento de scroll:
///   los eventos llegan a otro ritmo, irregular, y pintar con ellos se veía a saltos. Entre evento y
///   evento se extrapola con la velocidad del dedo (como el scroll de macOS).
/// - Al soltar decide la página según la velocidad y anima con un muelle casi crítico.
/// Solo `offset` y `page` son observables, así SwiftUI solo actualiza el desplazamiento.
@MainActor @Observable
final class PagerPhysics {
    /// Posición en unidades de página (0 = primera página).
    private(set) var offset: CGFloat = 0
    /// Página de destino (la que marcan los puntos).
    private(set) var page: Int = 0

    @ObservationIgnored var pageCount = 1 { didSet { clampAfterCountChange() } }
    @ObservationIgnored var pageWidth: CGFloat = 1000
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var reduceMotion = false

    // Muelle: `response` en segundos y amortiguación (1 = crítico)
    @ObservationIgnored var response: CGFloat = 0.42
    @ObservationIgnored var damping: CGFloat = 0.92

    @ObservationIgnored private var velocity: CGFloat = 0           // páginas/segundo
    @ObservationIgnored private var target: CGFloat = 0
    @ObservationIgnored private var isTracking = false
    @ObservationIgnored private var raw: CGFloat = 0                // posición del dedo sin rebote
    @ObservationIgnored private var gestureStartPage = 0
    @ObservationIgnored private var lastChangeTime: TimeInterval = 0
    @ObservationIgnored private var axisIsVertical: Bool?
    @ObservationIgnored private var lastWheelFlip: TimeInterval = 0
    @ObservationIgnored private var link: CADisplayLink?
    /// Intervalo medio entre eventos de scroll (para extrapolar como mucho un intervalo).
    @ObservationIgnored private var eventInterval: CGFloat = 1.0 / 90.0
    @ObservationIgnored private var gestureEvents = 0
    @ObservationIgnored private var gestureBegan: TimeInterval = 0
    @ObservationIgnored private var proxy: DisplayLinkProxy?

    var isAnimating: Bool { link != nil || isTracking }

    // MARK: API

    func go(to newPage: Int, initialVelocity: CGFloat? = nil) {
        let p = max(0, min(newPage, pageCount - 1))
        page = p
        target = CGFloat(p)
        if let v = initialVelocity { velocity = v }
        if reduceMotion {
            offset = target
            velocity = 0
            stopLink()
        } else {
            startLink()
        }
    }

    func jump(to newPage: Int) {
        let p = max(0, min(newPage, pageCount - 1))
        stopLink()
        page = p
        target = CGFloat(p)
        offset = target
        velocity = 0
    }

    // MARK: eventos de scroll

    /// Devuelve true si el evento se usó.
    @discardableResult
    func handleScroll(_ e: NSEvent) -> Bool {
        let isGesture = e.phase != [] || e.momentumPhase != []

        // Rueda de ratón: cada "golpe" cambia una página (con pausa para no saltar varias)
        if !isGesture {
            let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
            guard abs(d) > 0.5, e.timestamp - lastWheelFlip > 0.3 else { return true }
            lastWheelFlip = e.timestamp
            go(to: page + (d < 0 ? 1 : -1))
            return true
        }

        // Ignoramos la inercia del sistema: la ponemos nosotros con el muelle
        if e.momentumPhase != [] { return true }

        if e.phase.contains(.began) || e.phase.contains(.mayBegin) {
            stopLink()
            isTracking = true
            raw = unRubberBand(offset)
            velocity = 0
            gestureStartPage = page
            lastChangeTime = e.timestamp
            axisIsVertical = nil
            gestureEvents = 0
            gestureBegan = e.timestamp
            startLink()
        }

        if e.phase.contains(.changed) {
            if !isTracking {               // por si nos perdimos el .began
                isTracking = true
                raw = offset
                gestureStartPage = page
                lastChangeTime = e.timestamp
                gestureEvents = 0
                gestureBegan = e.timestamp
                startLink()
            }
            let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
            if axisIsVertical == nil, abs(dx) + abs(dy) > 0.5 { axisIsVertical = abs(dy) > abs(dx) }
            let d = (axisIsVertical ?? false) ? dy : dx
            let dp = -d / max(pageWidth, 1)
            raw += dp
            let dt = max(e.timestamp - lastChangeTime, 1.0 / 240.0)
            lastChangeTime = e.timestamp
            let instant = dp / CGFloat(dt)
            velocity = velocity * 0.55 + instant * 0.45
            eventInterval = eventInterval * 0.8 + CGFloat(min(dt, 1.0 / 30.0)) * 0.2
            gestureEvents += 1
            if link == nil { offset = rubberBand(raw) }   // sin display link (no debería pasar)
        }

        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            guard isTracking else { return true }
            isTracking = false
            if DebugLog.enabled, gestureEvents > 1 {
                let secs = e.timestamp - gestureBegan
                DebugLog.write(String(format: "scroll: %d events in %.3fs = %.0f Hz", gestureEvents, secs,
                                      Double(gestureEvents) / max(secs, 0.001)))
            }
            // el muelle parte de lo que se ve ahora (sin saltar a la posición sin extrapolar)
            // si el dedo se paró antes de soltar, no hay velocidad
            if e.timestamp - lastChangeTime > 0.08 { velocity = 0 }
            var next = Int((offset + velocity * 0.12).rounded())
            if abs(velocity) > 0.9 {
                next = velocity > 0 ? gestureStartPage + 1 : gestureStartPage - 1
            }
            next = max(gestureStartPage - 1, min(gestureStartPage + 1, next))
            go(to: next, initialVelocity: velocity)
        }
        return true
    }

    // MARK: física

    private func rubberBand(_ x: CGFloat) -> CGFloat {
        let maxO = CGFloat(max(pageCount - 1, 0))
        if x < 0 { return -band(-x) }
        if x > maxO { return maxO + band(x - maxO) }
        return x
    }

    private func unRubberBand(_ y: CGFloat) -> CGFloat {
        let maxO = CGFloat(max(pageCount - 1, 0))
        if y < 0 { return -unband(-y) }
        if y > maxO { return maxO + unband(y - maxO) }
        return y
    }

    /// Rebote estilo iOS: (1 - 1/(x·c/d + 1))·d
    @ObservationIgnored private let bandC: CGFloat = 0.55
    @ObservationIgnored private let bandD: CGFloat = 0.28
    private func band(_ o: CGFloat) -> CGFloat { (1 - 1 / (o * bandC / bandD + 1)) * bandD }
    private func unband(_ y: CGFloat) -> CGFloat {
        let yy = min(y, bandD * 0.999)
        return (bandD / bandC) * (1 / (1 - yy / bandD) - 1)
    }

    // Medición (solo con el registro de depuración): fotogramas reales por animación
    @ObservationIgnored private var statTicks = 0
    @ObservationIgnored private var statStart: CFTimeInterval = 0
    @ObservationIgnored private var statInterval: CFTimeInterval = 0

    private func step(_ link: CADisplayLink) {
        if DebugLog.enabled {
            if statTicks == 0 { statStart = link.timestamp; statInterval = link.targetTimestamp - link.timestamp }
            statTicks += 1
        }
        if isTracking {
            // Posición del dedo en el momento en que se verá este fotograma, extrapolada como
            // mucho un intervalo entre eventos (si el dedo se para, no se pasa de largo)
            let ahead = CGFloat(max(0, link.targetTimestamp - lastChangeTime))
            let predicted = raw + velocity * min(ahead, eventInterval)
            offset = rubberBand(predicted)
            return
        }
        let dt = CGFloat(max(1.0 / 240.0, min(link.targetTimestamp - link.timestamp, 1.0 / 30.0)))
        let k = pow(2 * .pi / response, 2)
        let c = 4 * .pi * damping / response
        var x = offset, v = velocity
        let steps = 4
        let h = dt / CGFloat(steps)
        for _ in 0 ..< steps {
            let a = -k * (x - target) - c * v
            v += a * h
            x += v * h
        }
        velocity = v
        if abs(x - target) < 0.0004 && abs(v) < 0.01 {
            offset = target
            velocity = 0
            stopLink()
        } else {
            offset = x
        }
    }

    private func startLink() {
        guard link == nil else { return }
        let proxy = self.proxy ?? DisplayLinkProxy { [weak self] link in
            MainActor.assumeIsolated { self?.step(link) }
        }
        self.proxy = proxy
        let l: CADisplayLink
        if let window {
            l = window.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        } else if let screen = NSScreen.main {
            l = screen.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        } else {
            offset = target
            return
        }
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func stopLink() {
        if DebugLog.enabled, statTicks > 1, let link {
            let elapsed = link.timestamp - statStart
            let fps = Double(statTicks - 1) / max(elapsed, 0.0001)
            let ticks = statTicks, interval = statInterval
            DebugLog.write(String(format: "pager: %d frames in %.3fs = %.0f fps (target interval %.2f ms)",
                                  ticks, elapsed, fps, interval * 1000))
        }
        statTicks = 0
        link?.invalidate()
        link = nil
    }

    private func clampAfterCountChange() {
        if page > pageCount - 1 { go(to: pageCount - 1) }
    }
}

/// CADisplayLink necesita un objetivo NSObject.
final class DisplayLinkProxy: NSObject {
    let handler: (CADisplayLink) -> Void
    init(_ handler: @escaping (CADisplayLink) -> Void) { self.handler = handler }
    @objc func tick(_ link: CADisplayLink) { handler(link) }
}
