import AppKit
import Vision
let albums = ["Don Toliver After Party Heaven or Hell","Don Toliver Life of a Don","Don Toliver Love Sick","Don Toliver Hardstone Psycho","Don Toliver Octane","Travis Scott Astroworld","Travis Scott Utopia","The Weeknd After Hours","Kavinsky Nightcall","Pink Floyd Wish You Were Here","Daft Punk Random Access Memories","Coldplay Parachutes","Tame Impala Currents","PNL Deux frères","Arctic Monkeys AM","Gorillaz Plastic Beach","Kendrick Lamar good kid maad city","Tyler The Creator Call Me If You Get Lost","Frank Ocean Blonde","M83 Hurry Up We're Dreaming"]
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
