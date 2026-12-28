/// Position dans une vidéo, en secondes.
struct VideoPosition {
    var current: Double
    var duration: Double
}

/// 65 devient « 1:05 », 3723 devient « 1:02:03 ».
func clock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds < 360_000 else { return "–:––" }
    let total = max(0, Int(seconds))
    let hours = total / 3600, minutes = total / 60 % 60, rest = total % 60
    func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
    return hours > 0 ? "\(hours):\(two(minutes)):\(two(rest))" : "\(minutes):\(two(rest))"
}

/// Repli si le navigateur ne donne qu'un texte :
/// « 1 minute 5 secondes sur 10 minutes 3 secondes » devient 65 sur 603.
func videoTimes(in text: String) -> VideoPosition? {
    let numbers = text.split(whereSeparator: { !$0.isNumber }).compactMap { Double(String($0)) }
    guard numbers.count >= 2, numbers.count % 2 == 0 else { return nil }
    func seconds(_ part: ArraySlice<Double>) -> Double { part.reduce(0) { $0 * 60 + $1 } }
    let half = numbers.count / 2
    let found = VideoPosition(current: seconds(numbers[..<half]), duration: seconds(numbers[half...]))
    return found.duration > 1 && found.current <= found.duration ? found : nil
}
