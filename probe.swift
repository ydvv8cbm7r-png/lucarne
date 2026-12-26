import AppKit
import Vision
let albums = ["Don Toliver Life of a Don","Don Toliver Love Sick","Don Toliver Hardstone Psycho","Don Toliver Octane","Gorillaz Plastic Beach","M83 Hurry Up We're Dreaming","Daft Punk Random Access Memories","Larry June Spaceships on the Blade","Curren$y Continuance","Larry June The Great Escape","Kavinsky ProtoVision","Rick Ross Port of Miami","Curren$y Pilot Talk III","Avicii True","Rachel Platten Wildfire","Adele 25 Set Fire to the Rain","The Beach Boys Little Deuce Coupe","Wiz Khalifa Blacc Hollywood","Bon Iver For Emma Forever Ago","Post Malone Beerbongs"]
for name in albums {
  autoreleasepool {
    var c = URLComponents(string: "https://itunes.apple.com/search")!
    c.queryItems = [.init(name:"term",value:name),.init(name:"entity",value:"album"),.init(name:"limit",value:"1"),.init(name:"country",value:"us")]
    guard let d = try? Data(contentsOf: c.url!), let j = try? JSONSerialization.jsonObject(with: d) as? [String:Any], let r = (j["results"] as? [[String:Any]])?.first,
      let a = r["artworkUrl100"] as? String, let u = URL(string: a.replacingOccurrences(of: "100x100", with: "1000x1000")), let data = try? Data(contentsOf: u),
      let img = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print("ALBUM", name, "introuvable"); return }
    let s = 1000, ctx = CGContext(data:nil,width:s,height:s,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high; ctx.draw(img,in:CGRect(x:0,y:0,width:s,height:s))
    let jpg = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using:.png,properties:[:])!
    try! jpg.write(to: URL(fileURLWithPath: "out/\(albums.firstIndex(of:name)!+100).png"))
  }
}
