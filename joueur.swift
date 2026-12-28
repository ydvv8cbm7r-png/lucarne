import AVFoundation
// Joue en boucle un morceau dessiné : une grosse caisse à 120 battements par minute et quelques notes.
let rate = 48_000.0, count = AVAudioFrameCount(rate * 4)
let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
sound.frameLength = count
for i in 0..<Int(count) {
    let t = Double(i) / rate, beat = t.truncatingRemainder(dividingBy: 0.5)
    let kick = sin(2 * .pi * (55 + 90 * exp(-beat * 30)) * beat) * exp(-beat * 9)
    let note = [220.0, 330, 440, 660][Int(t * 2) % 4]
    let value = Float(0.5 * kick + 0.16 * sin(2 * .pi * note * t) + 0.05 * Double.random(in: -1...1) * exp(-(t * 4).truncatingRemainder(dividingBy: 1) * 12))
    sound.floatChannelData![0][i] = value
    sound.floatChannelData![1][i] = value
}
let engine = AVAudioEngine(), player = AVAudioPlayerNode()
engine.attach(player)
engine.connect(player, to: engine.mainMixerNode, format: format)
do { try engine.start() } catch { print("JOUEUR refusé : \(error)"); exit(1) }
player.scheduleBuffer(sound, at: nil, options: .loops)
player.play()
print("JOUEUR joue")
RunLoop.main.run()
