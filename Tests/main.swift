// Tests de la logique : bash test.sh
import CoreGraphics
import Foundation

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "OK    \(name)" : "ÉCHEC \(name)")
    if !ok { failures += 1 }
}

// Place de l'encoche : MacBook Air 13 pouces.
let air = CGRect(x: 0, y: 0, width: 1470, height: 956)
let real = NotchGeometry.make(screen: air, safeTop: 32, leftArea: 642, rightArea: 643, menuBar: 37)
check("vraie encoche : largeur entre les deux zones", real.real && real.notch == CGSize(width: 185, height: 32))
let closed = real.frame(real.closedSize)
check("fenêtre collée en haut", closed.maxY == air.maxY)
check("fenêtre centrée", abs(closed.midX - air.midX) <= 0.5)
check("activité : une aile de chaque côté",
      real.activitySize.width == 185 + 2 * NotchGeometry.wing && real.activitySize.height == 32)
check("ouverte : sous l'encoche",
      real.openedSize == CGSize(width: NotchGeometry.openArea.width, height: 32 + NotchGeometry.openArea.height))
check("tailles selon l'état",
      real.size(for: .closed) == real.closedSize && real.size(for: .activity) == real.activitySize
      && real.size(for: .open) == real.openedSize)

// Écran sans encoche, placé à gauche de l'écran principal.
let side = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
let virtual = NotchGeometry.make(screen: side, safeTop: 0, leftArea: nil, rightArea: nil, menuBar: 25)
check("sans encoche : encoche simulée",
      !virtual.real && virtual.notch == CGSize(width: NotchGeometry.virtualWidth, height: 25))
check("sans encoche : sur le bon écran",
      virtual.frame(virtual.closedSize).maxY == 1280 && virtual.frame(virtual.closedSize).midX == -960)
check("barre des menus masquée : hauteur minimale",
      NotchGeometry.make(screen: side, safeTop: 0, leftArea: nil, rightArea: nil, menuBar: 0).notch.height == 24)

// Musique et Spotify.
let playing = NowPlaying.parse(["Player State": "Playing", "Name": "Titre", "Artist": "Artiste"], source: "Musique")
check("lecture lue", playing == NowPlaying(title: "Titre", artist: "Artiste", playing: true, source: "Musique"))
let paused = NowPlaying.parse(["Player State": "Paused", "Name": "Titre"], source: "Musique")
check("pause lue", paused?.playing == false && paused?.artist == "")
check("arrêt ignoré", NowPlaying.parse(["Player State": "Stopped"], source: "Musique") == nil)
check("sans titre ignoré", NowPlaying.parse(["Player State": "Playing"], source: "Musique") == nil)
let spotify = NowPlaying(title: "Autre", artist: "", playing: false, source: "Spotify")
check("un lecteur en pause ne remplace pas celui qui joue",
      NowPlaying.merge(current: playing, new: spotify, source: "Spotify") == playing)
check("l'arrêt d'un autre lecteur ne change rien",
      NowPlaying.merge(current: playing, new: nil, source: "Spotify") == playing)
check("l'arrêt du lecteur efface le titre",
      NowPlaying.merge(current: playing, new: nil, source: "Musique") == nil)
check("la pause du même lecteur est gardée",
      NowPlaying.merge(current: playing, new: paused, source: "Musique") == paused)
check("un lecteur qui joue prend la place",
      NowPlaying.merge(current: paused, new: NowPlaying(title: "Autre", artist: "", playing: true, source: "Spotify"),
                       source: "Spotify")?.source == "Spotify")

// Annonces de Rebord.
check("réglage lu", LevelNotice.parse(["kind": "volume", "value": 0.4]) == LevelNotice(kind: .volume, value: 0.4))
check("valeur en texte", LevelNotice.parse(["kind": "keyboard", "value": "0.5"])?.value == 0.5)
check("valeur bornée", LevelNotice.parse(["kind": "brightness", "value": 3.0])?.value == 1)
check("réglage inconnu refusé", LevelNotice.parse(["kind": "autre", "value": 0.4]) == nil)
check("valeur absente refusée", LevelNotice.parse(["kind": "volume"]) == nil)
check("annonce vide refusée", LevelNotice.parse(nil) == nil)
check("symbole du son coupé", LevelNotice(kind: .volume, value: 0).symbol == "speaker.slash.fill")

// Ce qui s'affiche à côté de l'encoche.
let level = LevelNotice(kind: .volume, value: 0.2)
let battery = BatteryState(percent: 80, charging: true, plugged: true)
check("le réglage passe avant tout",
      NotchRules.activity(level: level, charge: battery, musicPlaying: true) == .level(level))
check("puis le chargeur", NotchRules.activity(level: nil, charge: battery, musicPlaying: true) == .charge(battery))
check("puis la musique", NotchRules.activity(level: nil, charge: nil, musicPlaying: true) == .music)
check("sinon rien", NotchRules.activity(level: nil, charge: nil, musicPlaying: false) == nil)
check("ouverte l'emporte", NotchRules.state(open: true, activity: nil) == .open)
check("fermée ou avec activité",
      NotchRules.state(open: false, activity: nil) == .closed
      && NotchRules.state(open: false, activity: .music) == .activity)
let unplugged = BatteryState(percent: 80, charging: false, plugged: false)
check("branchement signalé", NotchRules.plugChanged(from: unplugged, to: battery))
check("pas à la première lecture", !NotchRules.plugChanged(from: nil, to: battery))
check("pas pour un simple pourcentage",
      !NotchRules.plugChanged(from: unplugged, to: BatteryState(percent: 79, charging: false, plugged: false)))

// Fichiers posés.
let a = URL(fileURLWithPath: "/tmp/a.txt"), b = URL(fileURLWithPath: "/tmp/b.txt")
check("le dernier en tête, sans doublon", Shelf.adding([b, b], to: [a, b]) == [b, a])
let many = (1...20).map { URL(fileURLWithPath: "/tmp/\($0).txt") }
check("limite respectée", Shelf.adding(many, to: []).count == Shelf.limit)

if failures > 0 { fatalError("\(failures) test(s) en échec") }
