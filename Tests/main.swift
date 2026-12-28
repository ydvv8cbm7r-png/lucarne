// Tests de la logique : bash test.sh
import CoreGraphics
import Foundation

setvbuf(stdout, nil, _IONBF, 0)   // un échec doit dire lequel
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
check("album lu", NowPlaying.parse(["Player State": "Playing", "Name": "T", "Album": "Disque"],
                                   source: "Musique")?.album == "Disque")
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
check("en plein écran, rien ne s'affiche",
      NotchRules.activity(level: level, charge: battery, musicPlaying: true, hushed: true) == nil)

// Plein écran.
let desk: [String: Any] = ["Display Identifier": "AAA", "Current Space": ["type": 0]]
let movie: [String: Any] = ["Display Identifier": "BBB", "Current Space": ["type": 4]]
check("bureau ordinaire", FullScreenRule.spaceIsFullScreen([desk, movie], display: "AAA") == false)
check("bureau en plein écran", FullScreenRule.spaceIsFullScreen([desk, movie], display: "BBB") == true)
check("écrans à bureau commun", FullScreenRule.spaceIsFullScreen(
    [["Display Identifier": "Main", "Current Space": ["type": 4]]], display: "AAA") == true)
check("écran inconnu : on ne sait pas",
      FullScreenRule.spaceIsFullScreen([desk, movie], display: "CCC") == nil)
let laptop = CGRect(x: 0, y: 0, width: 1470, height: 956)
check("lecteur qui couvre tout : plein écran", FullScreenRule.covers(laptop, screen: laptop))
check("fenêtre agrandie : pas un plein écran",
      !FullScreenRule.covers(CGRect(x: 0, y: 32, width: 1470, height: 924), screen: laptop))
check("fenêtre ordinaire : pas un plein écran",
      !FullScreenRule.covers(CGRect(x: 100, y: 100, width: 800, height: 600), screen: laptop))
check("fenêtre : de la place pour le panneau et son ombre",
      real.windowSize.width > real.openedSize.width && real.windowSize.height > real.openedSize.height)
let hot = real.hotRect(for: .closed)
check("zone sensible : la forme, en haut au centre",
      hot.width == real.closedSize.width && hot.maxY == real.windowSize.height + 2
      && abs(hot.midX - real.windowSize.width / 2) < 0.5)

// La platine.
var platter = Platter()
check("à l'arrêt, le disque ne bouge pas", platter.angle(at: 10) == 0 && platter.speed(at: 10) == 0)
platter.set(spinning: true, at: 10)
check("il part avec de l'élan", platter.speed(at: 10.1) > 0 && platter.speed(at: 10.1) < Platter.speed / 2)
check("puis tourne à 33 tours", abs(platter.speed(at: 15) - Platter.speed) < 0.01)
let before = platter.angle(at: 15)
platter.set(spinning: false, at: 15)
check("à la pause, l'angle ne saute pas", abs(platter.angle(at: 15) - before.truncatingRemainder(dividingBy: 360)) < 0.001)
check("il ralentit puis s'arrête", platter.speed(at: 15.2) > 50 && platter.speed(at: 20) < 0.01)

// Styles.
check("un clic fait le tour des pochettes",
      CoverStyle.allCases.count == 3 && CoverStyle.square.next.next.next == .square)
check("un clic fait le tour des spectres",
      SpectrumStyle.allCases.count == 4 && SpectrumStyle.bars.next.next.next.next == .bars)

// Journal de mise à jour.
check("étape lue", UpdateLog.read("ETAPE Téléchargement…\n") == .working("Téléchargement…"))
check("déjà à jour", UpdateLog.read("ETAPE Recherche…\nAJOUR\n") == .upToDate)
check("échec gardé même après d'autres lignes",
      UpdateLog.read("ECHEC Pas de réseau.\nautre\n") == .failed("Pas de réseau."))
check("journal vide", UpdateLog.read("") == nil)
check("pas à la première lecture", !NotchRules.plugChanged(from: nil, to: battery))
check("pas pour un simple pourcentage",
      !NotchRules.plugChanged(from: unplugged, to: BatteryState(percent: 79, charging: false, plugged: false)))

// L'heure à la couleur de la pochette.
let pinkInk = RGB(r: 0.9, g: 0.35, b: 0.6)
for ground in [RGB(r: 0, g: 0, b: 0), RGB(r: 0.9, g: 0.4, b: 0.65), RGB(r: 0.5, g: 0.5, b: 0.5), RGB(r: 1, g: 1, b: 1)] {
    check("heure lisible sur \(ground)", pinkInk.ink(on: ground).contrast(with: ground) >= 3)
}
let inked = pinkInk.ink(on: RGB(r: 0, g: 0, b: 0))
check("elle garde sa couleur", inked.r > inked.b && inked.b > inked.g && inked.r - inked.g > 0.3)

// Batterie.
func cell(_ percent: Int, _ plugged: Bool) -> BatteryState { BatteryState(percent: percent, charging: plugged, plugged: plugged) }
check("branché : pleine vitesse", PowerPlan.current(.auto, battery: cell(10, true), lowPower: false) == .full)
check("sur batterie : économie", PowerPlan.current(.auto, battery: cell(80, false), lowPower: false) == .saver)
check("batterie basse ou mode économie : minimum", PowerPlan.current(.auto, battery: cell(20, false), lowPower: false) == .minimal
      && PowerPlan.current(.auto, battery: cell(90, true), lowPower: true) == .minimal)
check("Mac sans batterie : pleine vitesse", PowerPlan.current(.auto, battery: nil, lowPower: false) == .full)
check("« Jamais » et « Toujours »", PowerPlan.current(.never, battery: cell(5, false), lowPower: true) == .full
      && PowerPlan.current(.always, battery: cell(90, true), lowPower: false) == .saver)

// Nouvelle version.
check("0.10 passe après 0.9", Release.isNewer("0.10.0", than: "0.9.2") && !Release.isNewer("0.9.2", than: "0.10.0"))
check("même version, pas de point", !Release.isNewer("0.8.1", than: "0.8.1") && !Release.isNewer("0.8", than: "0.8.0"))
check("numéro illisible ignoré", !Release.isNewer("", than: "0.8.1") && !Release.isNewer("1.x", than: "0.8.1") && !Release.isNewer("1.0", than: ""))
check("numéro lu dans un Info.plist", Release.version(inPlist: Data("<plist version=\"1.0\"><dict><key>CFBundleShortVersionString</key><string>1.2.3</string></dict></plist>".utf8)) == "1.2.3")
check("page d'erreur ignorée", Release.version(inPlist: Data("404: Not Found".utf8)) == nil)

// Fichiers posés.
let a = URL(fileURLWithPath: "/tmp/a.txt"), b = URL(fileURLWithPath: "/tmp/b.txt")
check("le dernier en tête, sans doublon", Shelf.adding([b, b], to: [a, b]) == [b, a])
let many = (1...20).map { URL(fileURLWithPath: "/tmp/\($0).txt") }
check("limite respectée", Shelf.adding(many, to: []).count == Shelf.limit)

// Couleur tirée de la pochette.
func pixels(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ count: Int = 100) -> [UInt8] {
    (0..<count).flatMap { _ in [r, g, b, 255] }
}
let red = Palette.accent(pixels: pixels(220, 30, 30))
check("pochette rouge", red.r > 0.8 && red.g < 0.6 && red.b < 0.6)
let blue = Palette.accent(pixels: pixels(30, 60, 200) + pixels(128, 128, 128))
check("le gris ne l'emporte pas sur le bleu", blue.b > blue.r && blue.b > blue.g)
check("pochette grise", Palette.accent(pixels: pixels(128, 128, 128)) == Palette.monochrome)
check("pochette noire", Palette.accent(pixels: pixels(0, 0, 0)) == Palette.monochrome)
check("couleur sombre rallumée", Palette.accent(pixels: pixels(10, 10, 60)).luminance >= 0.32)
let canvas = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
canvas.setFillColor(CGColor(srgbRed: 0.95, green: 0.5, blue: 0.05, alpha: 1))
canvas.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
let orange = Palette.accent(pixels: Palette.pixels(of: canvas.makeImage()!))
check("image orange lue dans le bon ordre", orange.r > orange.g && orange.g > orange.b)

// Barres au rythme du son.
func tone(_ hertz: Double, _ amplitude: Float = 0.05) -> [Float] {
    (0..<Spectrum.size).map { amplitude * Float(sin(2 * Double.pi * hertz * Double($0) / 48_000)) }
}
func loudest(_ levels: [Float]) -> Int { levels.indices.max { levels[$0] < levels[$1] } ?? -1 }
check("grave à gauche", loudest(Spectrum.levels(tone(100), sampleRate: 48_000)) == 0)
check("médium au milieu", loudest(Spectrum.levels(tone(1_200), sampleRate: 48_000)) == 3)
check("aigu à droite", loudest(Spectrum.levels(tone(8_000), sampleRate: 48_000)) == 5)
var scale = BarScale()
let silence = [Float](repeating: 0, count: Spectrum.size)
check("silence : barres plates", scale.heights(Spectrum.levels(silence, sampleRate: 48_000)).allSatisfy { $0 == 0 })
let strong = scale.heights([Float](repeating: -10, count: Spectrum.count))[0]
let weak = scale.heights([Float](repeating: -22, count: Spectrum.count))[0]
check("temps fort puis temps faible", strong == 1 && weak > 0.3 && weak < 0.7)
check("la barre monte plus vite qu'elle ne redescend",
      Spectrum.follow([0], [1])[0] > 1 - Spectrum.follow([1], [0])[0])
check("son coupé : barres plates", Spectrum.gain(volume: 0) == 0)
check("volume fort : barres plus hautes", Spectrum.gain(volume: 1) > Spectrum.gain(volume: 0.2))
check("mouvement de secours entre 0 et 1", (0..<100).allSatisfy { step in
    Spectrum.imitation(at: Double(step) * 0.1).allSatisfy { $0 >= 0 && $0 <= 1 }
})

// Pochette cherchée chez Apple.
let answer = Data("""
{"resultCount":3,"results":[
 {"trackName":"Get Lucky","artistName":"Autre Groupe","collectionName":"Reprises","artworkUrl100":"https://a/x/100x100bb.jpg"},
 {"trackName":"Get Lucky (Radio Edit)","artistName":"Daft Punk","collectionName":"Get Lucky","artworkUrl100":"https://a/single/100x100bb.jpg"},
 {"trackName":"Get Lucky","artistName":"Daft Punk","collectionName":"Random Access Memories","artworkUrl100":"https://a/album/100x100bb.jpg"}]}
""".utf8)
check("pochette du bon album, en grand",
      StoreSearch.artwork(in: answer, title: "Get Lucky", artist: "Daft Punk",
                          album: "Random Access Memories")?.absoluteString == "https://a/album/2000x2000bb.jpg")
check("autre artiste refusé", StoreSearch.artwork(in: answer, title: "Get Lucky", artist: "Inconnu", album: "") == nil)
check("réponse illisible", StoreSearch.artwork(in: Data("non".utf8), title: "a", artist: "b", album: "") == nil)
let search = StoreSearch.url(title: "Été 90 (Remix)", artist: "A+B", country: "fr")?.absoluteString ?? ""
check("adresse de recherche", search.hasPrefix("https://itunes.apple.com/search?term=a%2Bb%20ete%2090&")
      && search.contains("country=fr"))

func shop(_ track: String, _ artist: String, _ album: String) -> Data {
    try! JSONSerialization.data(withJSONObject: ["results": [["trackName": track, "artistName": artist, "collectionName": album, "artworkUrl100": "https://a/x/100x100bb.jpg"]]])
}
check("apostrophes et ponctuation différentes", StoreSearch.artwork(in: shop("Don’t Stop", "Artiste", "X"), title: "Don't Stop!", artist: "Artiste", album: "") != nil)
check("« feat. » sans parenthèses", StoreSearch.artwork(in: shop("Titre (feat. Untel)", "Artiste", "X"), title: "Titre feat. Untel", artist: "Artiste & Untel", album: "") != nil)
check("le bon album suffit, avec le bon artiste", StoreSearch.artwork(in: shop("Autre titre", "Artiste", "Mon Album - Single"), title: "Titre", artist: "Artiste", album: "Mon Album") != nil
      && StoreSearch.artwork(in: shop("Autre titre", "Quelqu'un", "Mon Album"), title: "Titre", artist: "Artiste", album: "Mon Album") == nil)
check("titres qui ne sont pas en alphabet latin", StoreSearch.artwork(in: shop("夜に駆ける", "YOASOBI", "X"), title: "夜に駆ける", artist: "YOASOBI", album: "") != nil)
check("recherches de plus en plus larges", StoreSearch.searches(title: "T", artist: "A & B", main: "A", album: "L", country: "fr").count == 6
      && StoreSearch.searches(title: "T", artist: "A", main: "A", album: "", country: "us").count == 2)

let deezer = Data(#"{"data":[{"title":"Au DD","artist":{"name":"PNL"},"album":{"title":"Au DD","cover_xl":"https://d/un/1000x1000-0.jpg"}},{"title":"Au DD","artist":{"name":"PNL"},"album":{"title":"Deux frères","cover_xl":"https://d/deux/1000x1000-0.jpg"}}]}"#.utf8)
check("réponse de Deezer : le bon album d'abord", StoreSearch.match(in: deezer, title: "Au DD", artist: "PNL", album: "Deux frères")?.address.absoluteString == "https://d/deux/1400x1400-0.jpg")
check("un autre album n'est pas exact", StoreSearch.match(in: deezer, title: "Au DD", artist: "PNL", album: "Inconnu")?.exact == false)

// Vidéo annoncée par Rebord.
let scrub = VideoNotice.parse(["jumps": 3, "current": 65.0, "duration": 600])
check("vidéo lue", scrub == VideoNotice(jumps: 3, current: 65, duration: 600))
check("montant avec position", scrub?.amount == "+15 s" && scrub?.symbol == "goforward")
let back = VideoNotice.parse(["jumps": -2])
check("recul sans position", back?.amount == "−2" && back?.symbol == "gobackward" && back?.current == nil)
check("position bornée", VideoNotice.parse(["jumps": 1, "current": 900, "duration": 600])?.current == 600)
check("aucun saut refusé", VideoNotice.parse(["jumps": 0]) == nil && VideoNotice.parse(nil) == nil)
check("sauts illisibles refusés", VideoNotice.parse(["jumps": Double.nan]) == nil)

// La bande sous l'encoche.
let song = NowPlaying(title: "Titre", artist: "Artiste", playing: true, source: "Musique")
check("la vidéo passe après un réglage",
      NotchRules.activity(level: level, video: scrub, charge: nil, musicPlaying: true) == .level(level))
check("la vidéo avant la musique",
      NotchRules.activity(level: nil, video: scrub, charge: battery, musicPlaying: true) == .video(scrub!))
check("bande : position dans la vidéo",
      NotchRules.banner(for: .video(scrub!), song: nil) == .video(current: 65, duration: 600))
check("bande : rien sans position", NotchRules.banner(for: .video(back!), song: song) == nil)
check("bande : le titre avec la musique",
      NotchRules.banner(for: .music, song: song) == .song(title: "Titre", artist: "Artiste"))
check("copie : mot de passe reconnu", Clip.secret(["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]) && !Clip.secret(["public.utf8-plain-text"]))
check("copie : une ligne", Clip.line("  un\n\tdeux   trois ") == "un deux trois")
check("copie : lien", Clip.link("https://apple.com/fr ")?.host == "apple.com" && Clip.link("ftp://x.y") == nil && Clip.link("voir https://a.b") == nil)
check("copie : couleur", Clip.color("#FF0000") == RGB(r: 1, g: 0, b: 0) && Clip.color("123456") == nil && Clip.color("#12") == nil)
// La batterie d'un casque, par les deux chemins.
let parts: [[String: Any]] = [
    ["Name": "InternalBattery-0", "Current Capacity": 64, "Max Capacity": 100],
    ["Name": "AirPods Pro de Timéo", "Part Identifier": "Left", "Current Capacity": 85, "Max Capacity": 100, "Accessory Category": "Headphone"],
    ["Name": "AirPods Pro de Timéo", "Part Identifier": "Right", "Current Capacity": 88, "Max Capacity": 100],
    ["Name": "AirPods Pro de Timéo", "Part Identifier": "Case", "Current Capacity": 60, "Max Capacity": 100],
    ["Name": "Magic Mouse", "Current Capacity": 12, "Max Capacity": 100]]
let pods = AccessoryCharge.read(power: parts, named: "AirPods Pro de Timéo")
check("batterie : les deux écouteurs et le boîtier", pods == AccessoryCharge(left: 85, right: 88, box: 60))
check("batterie : le plus vide compte", pods?.level == 85 && pods?.detail == "Boîtier 60 %")
check("batterie : un autre appareil n'est pas confondu", AccessoryCharge.read(power: parts, named: "Enceinte") == nil)
check("batterie : un casque d'une pièce", AccessoryCharge.read(power: parts, named: "magic  mouse")?.level == 12)
check("batterie : écouteurs déséquilibrés", AccessoryCharge(left: 40, right: 85, box: 60).detail == "G 40 %  D 85 %")
let profile = Data("""
{"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_on"},
"device_connected":[{"L\u{2019}AirPods de Zoé":{"device_batteryLevelCase":"71%","device_batteryLevelLeft":"100%","device_batteryLevelRight":"97%","device_minorType":"Headphones"}},
{"WH-1000XM4":{"device_batteryLevelMain":"55%"}},{"Sans batterie":{"device_minorType":"Headphones"}}],
"device_not_connected":[{"Vieux casque":{"device_batteryLevelMain":"3%"}}]}]}
""".utf8)
check("rapport : AirPods, malgré l'apostrophe", AccessoryCharge.read(profile: profile, named: "L'AirPods de Zoé") == AccessoryCharge(left: 100, right: 97, box: 71))
check("rapport : un casque", AccessoryCharge.read(profile: profile, named: "WH-1000XM4")?.level == 55)
check("rapport : pas de batterie annoncée", AccessoryCharge.read(profile: profile, named: "Sans batterie") == nil)
check("rapport : un appareil déconnecté ne compte pas", AccessoryCharge.read(profile: profile, named: "Vieux casque") == nil)
check("rapport : illisible", AccessoryCharge.read(profile: Data("rien".utf8), named: "X") == nil)
check("annonce : contour quand la batterie est connue",
      !Activity.sound(SoundOutput(name: "X", link: .bluetooth)).isAlert
      && Activity.sound(SoundOutput(name: "X", link: .bluetooth, charge: AccessoryCharge(single: 50))).isAlert)
check("sortie : AirPods Pro", SoundOutput(name: "AirPods Pro de Timéo", link: .bluetooth).symbol == "airpodspro")
check("sortie : Mac", SoundOutput(name: "Haut-parleurs MacBook Air", link: .builtIn).symbol == "laptopcomputer")
check("sortie : après la batterie, avant la musique",
      NotchRules.activity(level: nil, charge: nil, sound: SoundOutput(name: "X", link: .usb), musicPlaying: true) == .sound(SoundOutput(name: "X", link: .usb)))
check("bande : pas par-dessus un réglage", NotchRules.banner(for: .level(level), song: song) == nil)
check("la bande allonge la forme",
      real.size(for: .activity, banner: true).height == real.activitySize.height + NotchGeometry.bannerHeight
      && real.size(for: .closed, banner: true) == real.closedSize)
check("la zone sensible la suit", real.hotRect(for: .activity, banner: true).height
      == real.hotRect(for: .activity).height + NotchGeometry.bannerHeight)

// Batterie faible.
func charge(_ percent: Int, plugged: Bool = false) -> BatteryState {
    BatteryState(percent: percent, charging: plugged, plugged: plugged)
}
check("alerte à 20 %", NotchRules.lowCrossed(from: charge(21), to: charge(20)))
check("alerte à 10 %", NotchRules.lowCrossed(from: charge(11), to: charge(9)))
check("une seule fois par seuil", !NotchRules.lowCrossed(from: charge(20), to: charge(19)))
check("pas en charge", !NotchRules.lowCrossed(from: charge(21, plugged: true), to: charge(20, plugged: true)))
check("pas à la première lecture, batterie", !NotchRules.lowCrossed(from: nil, to: charge(5)))

// Durée annoncée, en millisecondes.
check("durée de Musique", NowPlaying.parse(["Player State": "Playing", "Name": "T", "Total Time": 215_000],
                                          source: "Musique")?.length == 215)
check("durée de Spotify", NowPlaying.parse(["Player State": "Playing", "Name": "T", "Duration": 185_000],
                                           source: "Spotify")?.length == 185)

// Avancement du morceau.
let playback = Playback(position: 10, duration: 100, read: 50, playing: true)
check("la position avance avec le temps", playback.position(at: 55) == 15)
check("elle s'arrête à la fin", playback.position(at: 500) == 100)
check("en pause, elle ne bouge pas", playback.moved(to: 60, playing: false).position(at: 90) == 20)
check("horloge", playClock(65) == "1:05" && playClock(3723) == "1:02:03" && playClock(-2) == "0:00")

// La place des cartes : toujours toute la largeur, quelles que soient celles qu'on garde.
var filled = true
for choice in 0..<16 {
    let middle = choice & 2 != 0, agenda = choice & 4 != 0, mirror = choice & 8 != 0
    let plan = PanelLayout.make(width: 556, music: choice & 1 != 0, middle: middle,
                                agenda: agenda, mirror: mirror)
    let shown = [plan.music, plan.middle, plan.side].filter { $0 > 0 }
    if shown.isEmpty { filled = filled && choice == 0; continue }
    let used = shown.reduce(0, +) + PanelLayout.gap * CGFloat(shown.count - 1)
    filled = filled && used == 556 && shown.allSatisfy { $0 >= PanelLayout.narrowSide }
}
check("les cartes gardées occupent toute la largeur", filled)
check("tout activé : comme avant",
      PanelLayout.make(width: 556, music: true, middle: true, agenda: true, mirror: true)
      == PanelLayout(music: 216, middle: 188, side: 132))
check("musique seule : tout le panneau",
      PanelLayout.make(width: 556, music: true, middle: false, agenda: false, mirror: false)
      == PanelLayout(music: 556, middle: 0, side: 0))
check("sans musique, l'agenda prend sa place",
      PanelLayout.make(width: 556, music: false, middle: true, agenda: true, mirror: true)
      == PanelLayout(music: 0, middle: 330, side: 216))
check("rien d'activé : aucune carte",
      PanelLayout.make(width: 556, music: false, middle: false, agenda: false, mirror: false).isEmpty)

// Dans combien de temps commence un rendez-vous.
var paris = Calendar(identifier: .gregorian)
paris.timeZone = TimeZone(identifier: "Europe/Paris")!
let noon = paris.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!
func soon(_ minutes: Double) -> String {
    let start = noon.addingTimeInterval(minutes * 60)
    return AgendaText.soon(start: start, end: start.addingTimeInterval(3600), now: noon, calendar: paris)
}
check("rendez-vous en cours", soon(-10) == "En cours")
check("dans quelques minutes", soon(25) == "Dans 25 min")
check("plus tard dans la journée", soon(120) == "Dans 2 h" && soon(185) == "Dans 3 h 05")
check("le lendemain et après", soon(24 * 60) == "Demain" && soon(47 * 60) == "Après-demain")

// La même barre à 60 et à 120 images par seconde.
func run(_ rate: Double) -> Float {
    var bars: [Float] = [0]
    for _ in 0..<Int(rate / 10) { bars = Spectrum.follow(bars, [1], elapsed: 1 / rate) }
    for _ in 0..<Int(rate / 10) { bars = Spectrum.follow(bars, [0.2], elapsed: 1 / rate) }
    return bars[0]
}
check("même mouvement à 30, 60 et 120 images par seconde", abs(run(120) - run(60)) < 0.01 && abs(run(60) - run(30)) < 0.01)

// Minuteur.
var watch = Countdown(seconds: 300, at: 1000)
check("minuteur : temps restant", watch.text(at: 1000) == "5:00" && watch.text(at: 1000.5) == "5:00" && watch.text(at: 1001) == "4:59")
watch.toggle(at: 1100)
check("en pause, il ne bouge pas", !watch.running && watch.left(at: 5000) == 200)
watch.toggle(at: 2000)
check("il reprend où il en était", watch.left(at: 2050) == 150)
watch.add(60, at: 2050)
check("une minute de plus", watch.left(at: 2050) == 210 && watch.total == 300)
check("fini à l'heure dite", !watch.done(at: 2259) && watch.done(at: 2260) && watch.fraction(at: 9999) == 0)
check("minuteur repris après un redémarrage", Countdown(total: 300, end: 1200, rest: 300, at: 1100)?.left(at: 1100) == 100)
check("minuteur dépassé oublié", Countdown(total: 300, end: 1000, rest: 300, at: 1100) == nil)
check("durée en clair", Countdown.name(1500) == "25 min" && Countdown.name(45) == "45 s")
check("un réglage passe avant le minuteur",
      NotchRules.activity(level: level, charge: nil, musicPlaying: true, timing: true) == .level(level))
check("le minuteur avant la musique",
      NotchRules.activity(level: nil, charge: nil, musicPlaying: true, timing: true) == .timer)
check("il sonne avant tout le reste, réglages et chargeur exceptés",
      NotchRules.activity(level: nil, charge: nil, musicPlaying: true, rung: 60, timing: true) == .rung(60))
check("rien en plein écran",
      NotchRules.activity(level: nil, charge: nil, musicPlaying: true, rung: 60, timing: true, hushed: true) == nil)

// Rappel et réunion en ligne.
let meeting = NextEvent(title: "Point", start: noon, end: noon.addingTimeInterval(3600), link: URL(string: "https://zoom.us/j/1"))
check("rappel cinq minutes avant", Reminder.due([meeting], now: noon.addingTimeInterval(-290), told: []) == meeting)
check("pas plus tôt", Reminder.due([meeting], now: noon.addingTimeInterval(-400), told: []) == nil)
check("pas après le début", Reminder.due([meeting], now: noon.addingTimeInterval(5), told: []) == nil)
check("une seule fois", Reminder.due([meeting], now: noon.addingTimeInterval(-200), told: [meeting.key]) == nil)
check("rejoindre au bon moment", meeting.joinable(at: noon.addingTimeInterval(-600)) && meeting.joinable(at: noon.addingTimeInterval(600))
      && !meeting.joinable(at: noon.addingTimeInterval(-3600)) && !meeting.joinable(at: noon.addingTimeInterval(4000)))
check("lien dans les notes", MeetingLink.find([nil, "Salle 3", "Rejoindre : <https://us02web.zoom.us/j/123?pwd=a>."])?.absoluteString == "https://us02web.zoom.us/j/123?pwd=a")
check("le premier lien utile", MeetingLink.find(["https://exemple.fr/x https://meet.google.com/abc-defg-hij"])?.host == "meet.google.com")
check("faux service refusé", MeetingLink.find(["https://zoom.us.exemple.com/j/1", "https://exemple.com/zoom.us/j", "http://zoom.us/j/1", "https://zoom.us@exemple.com/j"]) == nil)

// Balayages.
var hand = SwipeReader()
check("petit mouvement ignoré", hand.add(-20, 3) == nil)
check("vers la gauche", hand.add(-30, 2) == .left)
check("un seul ordre par geste", hand.add(-200, 0) == nil)
hand.begin()
check("vers le bas", hand.add(4, 60) == .down)
hand.begin()
check("diagonale ignorée", hand.add(60, 55) == nil)

// Ambiances : toutes différentes, pour que la bonne soit reconnue.
check("ambiances distinctes", Mood.allCases.allSatisfy { one in
    Mood.allCases.filter { $0.choice == one.choice }.count == 1
})
check("« Tout » active tout", Mood.all.choice == Choice())

// L'heure derrière le sujet de la pochette.
func subject(_ box: CGRect) -> [UInt8] {
    (0..<4096).map { box.contains(CGPoint(x: (Double($0 % 64) + 0.5) / 64, y: (Double($0 / 64) + 0.5) / 64)) ? 255 : 0 }
}
let place = CGRect(x: -0.4, y: 0.07, width: 0.8, height: 0.3)
check("une tête qui dépasse passe devant l'heure", ClockDepth.behind(subject(CGRect(x: 0.42, y: 0.2, width: 0.16, height: 0.8)), side: 64, clock: place))
check("un sujet qui cacherait l'heure reste derrière", !ClockDepth.behind(subject(CGRect(x: 0.1, y: 0, width: 0.8, height: 1)), side: 64, clock: place))
let sharp = subject(CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)), pair = ClockDepth.layers(sharp, side: 64)
check("découpage adouci", pair.count == 8192 && pair[2 * (32 * 64 + 32)] == 255 && pair[2 * (32 * 64 + 32) + 1] > 200
      && pair[2 * (32 * 64 + 22) + 1] > 0 && pair[1] == 0)
check("une personne détourée est retenue", ClockDepth.trusted(sharp, side: 64, pieces: 1, people: 0.9))
check("des morceaux au hasard sont écartés", !ClockDepth.trusted(sharp, side: 64, pieces: 4, people: 0)
      && !ClockDepth.trusted((0..<4096).map { ($0 % 64 + $0 / 64) % 9 == 0 ? 255 : 0 }, side: 64, pieces: 1, people: 0))
check("sujet trop petit ou trop grand ignoré", !ClockDepth.useful(subject(CGRect(x: 0, y: 0, width: 0.1, height: 0.1)))
      && !ClockDepth.useful(subject(CGRect(x: 0, y: 0, width: 1, height: 1))) && ClockDepth.useful(subject(CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.7))))

// Les pochettes vivantes.
func life(_ labels: [String: Float], dark: Float = 0.5, subject: Float = 0, people: Float = 0, warm: Float = 0) -> Life {
    Life(labels: labels, facts: Life.Facts(dark: dark, subject: subject, people: people, warm: warm))
}
check("toute pochette a de la fumée, sans feu", life([:]).smoke >= 0.5 && life([:]).fire == 0)
check("davantage de fumée autour d'une voiture, pas d'un bateau", life(["car": 0.8]).smoke > 0.8 && life(["car": 0.8, "boat": 0.8]).smoke < 0.8)
check("sans ciel ni fumée reconnus, le décor ne se déforme pas", life([:]).flow == 0 && life(["sky": 0.8]).flow == 1)
check("de l'eau pour l'océan", life(["ocean": 0.6]).ripple == 1 && life(["ocean": 0.02]).ripple == 0)
check("du feu seulement s'il y a des flammes", life(["fire": 0.7], warm: 0.2).fire > 0.9 && life(["fire": 0.7], warm: 0).fire == 0)
check("mouvement réglable", life([:]).times(0) == Life() && life([:]).times(0.5).smoke == life([:]).smoke / 2)
var hole32 = Field(side: 32)
for y in 10..<22 { for x in 10..<22 { hole32.at[y * 32 + x] = 1 } }
check("flou : la moyenne reste", abs(hole32.blurred(3).at[16 * 32 + 16] - 1) < 0.05 && Field(side: 8, all: 0.5).blurred(2).at.allSatisfy { abs($0 - 0.5) < 0.001 })
let night = Field(side: 64, all: 0.05), calm = Field(side: 64)
var lamp = night; for y in 30..<33 { for x in 30..<33 { lamp.at[y * 64 + x] = 1 } }
let found = LifeMap.zones(red: lamp, green: lamp, blue: lamp, still: calm, words: calm)
check("une lampe dans la nuit est repérée", found.bytes[4 * (31 * 64 + 31) + 2] > 60 && found.bytes[4 * (5 * 64 + 5) + 2] == 0 && found.dark > 0.9)
let frozen = LifeMap.zones(red: night, green: night, blue: night, still: Field(side: 64, all: 1), words: calm)
check("un visage ne se déforme pas", stride(from: 0, to: frozen.bytes.count, by: 4).allSatisfy { frozen.bytes[$0] == 0 && frozen.bytes[$0 + 1] == 0 })
var wall = Field(side: 64, all: 0.4); for i in 0..<4096 where i % 64 > 31 { wall.at[i] = 0.6 }
let walled = LifeMap.zones(red: wall, green: wall, blue: wall, still: calm, words: calm)
check("rien ne dérive près d'un bord franc", walled.bytes[4 * (32 * 64 + 29)] == 0 && walled.bytes[4 * (32 * 64 + 4)] > 200)
// Ce que les apps demandent à macOS : l'écran reste allumé pendant une vidéo.
let film: [NSNumber: [[String: Any]]] = [512: [["AssertType": "PreventUserIdleDisplaySleep", "AssertLevel": 255]]]
check("vidéo en cours : l'écran est tenu allumé", FullScreenRule.held(film, except: 99))
check("sauf si c'est nous (pause café)", !FullScreenRule.held(film, except: 512))
check("une app qui garde seulement le Mac éveillé ne compte pas",
      !FullScreenRule.held([7: [["AssertType": "PreventUserIdleSystemSleep", "AssertLevel": 255]]], except: 99))
check("une demande retirée ne compte pas", !FullScreenRule.held([7: [["AssertType": "NoDisplaySleepAssertion", "AssertLevel": 0]]], except: 99))
// Sur batterie, chaque image fait recomposer l'écran : des cadences que l'écran sait tenir.
check("cadences sur batterie", PowerPlan.full.barRate == nil && [PowerPlan.saver, .minimal].allSatisfy { 60 % ($0.barRate ?? 7) == 0 && 60 % ($0.ambientRate ?? 7) == 0 && ($0.barRate ?? 60) <= 20 })
check("le son arrive par gros paquets", Spectrum.packet(sampleRate: 44_100) == 2048 && Spectrum.packet(sampleRate: 96_000) == 4096)

let veil = Haze.pixels()
check("la brume se répète sans couture", (0..<Haze.side).allSatisfy { abs(Int(veil[$0 * Haze.side]) - Int(veil[$0 * Haze.side + Haze.side - 1])) < 9000 })
check("même album avec un invité", NowPlaying(title: "a", artist: "Don Toliver feat. Kali Uchis", album: "x", playing: true, source: "Musique").mainArtist == "Don Toliver")

if failures > 0 { fatalError("\(failures) test(s) en échec") }
