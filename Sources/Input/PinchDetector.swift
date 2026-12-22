import Foundation
import CoreGraphics
import os

// MARK: - Reconocedor (puro, se prueba en PinchDetectorTests)

/// Detecta el pellizco de 4-5 dedos (pulgar + tres dedos, como el original) comparando
/// la separación media de los dedos respecto a su centro. El gesto del sistema ("Apps")
/// está desactivado en los ajustes del trackpad para que no se abran los dos.
/// Un deslizamiento (cambiar de escritorio) mueve el centro pero no cambia la
/// separación, así que no se confunde.
struct PinchRecognizer {
    enum Gesture: Equatable { case pinchIn, spreadOut }

    /// 0…1: más alto = hace falta cerrar menos los dedos.
    var sensitivity: Double = 0.5
    /// El trackpad es más ancho que alto; las coordenadas vienen normalizadas 0…1.
    var aspect: CGFloat = 1.45
    /// Dedos necesarios para empezar el gesto.
    var requiredFingers = 4

    private var baseline: CGFloat?
    private var lastSpread: CGFloat = 0
    private var lastCount = 0
    private var fired = false
    private var lastFire: TimeInterval = -10
    private var framesWithEnough = 0

    var pinchThreshold: CGFloat { CGFloat(0.80 - 0.18 * sensitivity) }   // 0.80 … 0.62
    var spreadThreshold: CGFloat { CGFloat(1.22 + 0.18 * (1 - sensitivity)) } // 1.40 … 1.22

    /// Procesa un cuadro de contactos. Devuelve un gesto si se acaba de reconocer.
    mutating func process(points: [CGPoint], time: TimeInterval) -> Gesture? {
        let count = points.count
        defer { lastCount = count }

        // Al pellizcar a veces un dedo deja de detectarse: se tolera uno menos
        guard count >= requiredFingers - 1 else {
            reset()
            return nil
        }
        let spread = Self.spread(points, aspect: aspect)

        if baseline == nil {
            guard count >= requiredFingers else { return nil }
            framesWithEnough += 1
            guard framesWithEnough >= 2 else { lastSpread = spread; return nil }
            baseline = spread
            lastSpread = spread
            fired = false
            return nil
        }

        // Si cambia el número de dedos, se ajusta la base para que la proporción sea continua
        if count != lastCount, lastSpread > 0, let b = baseline {
            let ratio = lastSpread / b
            baseline = spread / max(ratio, 0.01)
        }
        lastSpread = spread

        guard !fired, let b = baseline, b > 0.01, time - lastFire > 0.4 else { return nil }
        let ratio = spread / b
        if ratio < pinchThreshold {
            fired = true
            lastFire = time
            return .pinchIn
        }
        if ratio > spreadThreshold {
            fired = true
            lastFire = time
            return .spreadOut
        }
        return nil
    }

    mutating func reset() {
        baseline = nil
        fired = false
        framesWithEnough = 0
        lastSpread = 0
    }

    static func spread(_ pts: [CGPoint], aspect: CGFloat) -> CGFloat {
        guard !pts.isEmpty else { return 0 }
        let cx = pts.map(\.x).reduce(0, +) / CGFloat(pts.count)
        let cy = pts.map(\.y).reduce(0, +) / CGFloat(pts.count)
        let total = pts.reduce(CGFloat(0)) { acc, p in acc + hypot((p.x - cx) * aspect, p.y - cy) }
        return total / CGFloat(pts.count)
    }
}

// MARK: - MultitouchSupport (framework privado)

/// Lee los contactos del trackpad con MultitouchSupport.framework (privado, cargado con dlopen).
/// Si no está disponible o cambia en una versión futura de macOS, simplemente no se activa.
final class PinchDetector: @unchecked Sendable {
    static let shared = PinchDetector()

    var onGesture: (@MainActor (PinchRecognizer.Gesture) -> Void)?

    private let lock = OSAllocatedUnfairLock(initialState: PinchRecognizer())
    private var devices: [UnsafeMutableRawPointer] = []
    private(set) var isRunning = false

    // Firmas C
    private typealias CreateListFn = @convention(c) () -> Unmanaged<CFMutableArray>?
    private typealias ContactCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private typealias RegisterFn = @convention(c) (UnsafeMutableRawPointer?, ContactCallback?) -> Void
    private typealias StartFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
    private typealias StopFn = @convention(c) (UnsafeMutableRawPointer?) -> Void

    private var register: RegisterFn?
    private var unregister: RegisterFn?
    private var start: StartFn?
    private var stop: StopFn?
    private var createList: CreateListFn?

    /// Disposición de MTTouch (96 bytes): estado en +20, posición normalizada (x,y) en +32/+36.
    private static let touchStride = 96
    private static let stateOffset = 20
    private static let positionOffset = 32

    private init() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW) else {
            NSLog("FreePad: MultitouchSupport no disponible; pellizco desactivado")
            return
        }
        func sym<T>(_ name: String, _: T.Type) -> T? {
            guard let p = dlsym(handle, name) else { return nil }
            return unsafeBitCast(p, to: T.self)
        }
        createList = sym("MTDeviceCreateList", CreateListFn.self)
        register = sym("MTRegisterContactFrameCallback", RegisterFn.self)
        unregister = sym("MTUnregisterContactFrameCallback", RegisterFn.self)
        start = sym("MTDeviceStart", StartFn.self)
        stop = sym("MTDeviceStop", StopFn.self)
    }

    var isAvailable: Bool { createList != nil && register != nil && start != nil }

    func setSensitivity(_ value: Double) {
        lock.withLock { $0.sensitivity = value }
    }

    func startListening() {
        guard isAvailable, !isRunning, let createList, let register, let start,
              let list = createList()?.takeRetainedValue() else { return }
        let count = CFArrayGetCount(list)
        for i in 0 ..< count {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            register(device, PinchDetector.callback)
            start(device, 0)
            devices.append(device)
        }
        // Mantener la lista viva mientras escuchamos
        retainedList = list
        isRunning = !devices.isEmpty
    }

    func stopListening() {
        guard isRunning else { return }
        for d in devices {
            unregister?(d, PinchDetector.callback)
            stop?(d)
        }
        devices.removeAll()
        retainedList = nil
        isRunning = false
        lock.withLock { $0.reset() }
    }

    private var retainedList: CFMutableArray?

    /// Se llama en un hilo del framework, a ~100 Hz mientras hay dedos.
    private static let callback: ContactCallback = { _, data, count, timestamp, _ in
        let n = Int(count)
        var points: [CGPoint] = []
        if let data, n > 0 {
            points.reserveCapacity(n)
            for i in 0 ..< n {
                let base = data.advanced(by: i * PinchDetector.touchStride)
                let state = base.load(fromByteOffset: PinchDetector.stateOffset, as: Int32.self)
                // 3 = flotando cerca, 4 = empieza a tocar, 5 = tocando, 6 = levantando
                guard state >= 3 && state <= 6 else { continue }
                let x = base.load(fromByteOffset: PinchDetector.positionOffset, as: Float.self)
                let y = base.load(fromByteOffset: PinchDetector.positionOffset + 4, as: Float.self)
                points.append(CGPoint(x: CGFloat(x), y: CGFloat(y)))
            }
        }
        let frame = points
        let detector = PinchDetector.shared
        let gesture = detector.lock.withLock { $0.process(points: frame, time: timestamp) }
        if let gesture {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { detector.onGesture?(gesture) }
            }
        }
        return 0
    }
}
