import Foundation

nonisolated func mix(_ from: Double, _ to: Double, t part: Double) -> Double {
    from + (to - from) * part
}

nonisolated func clamp(_ value: Double) -> Double {
    min(max(value, 0), 1)
}

/// 0 before `from`, 1 after `to` and smooth in between.
nonisolated func ramp(_ from: Double, _ to: Double, _ value: Double) -> Double {
    let part = clamp((value - from) / (to - from))
    return part * part * (3 - 2 * part)
}

nonisolated func easeOut(_ part: Double) -> Double {
    1 - pow(1 - clamp(part), 3)
}

nonisolated func ease(_ part: Double) -> Double {
    let part = clamp(part)
    return part < 0.5 ? 4 * part * part * part : 1 - pow(-2 * part + 2, 3) / 2
}

/// From 0 to 1 with some overshoot.
nonisolated func spring(_ time: Double, damping: Double, speed: Double) -> Double {
    guard time > 0 else { return 0 }
    let swing = speed * (1 - damping * damping).squareRoot()
    return 1 - exp(-damping * speed * time) * (cos(swing * time) + damping * speed / swing * sin(swing * time))
}

/// From 0 to 1, the same for the same seed, so a moment always looks the
/// same.
nonisolated func chance(_ seed: Double) -> Double {
    let value = sin(seed * 127.1 + 311.7) * 43758.5453
    return value - floor(value)
}
