import AppKit
import Vision
let albums = ["Don Toliver Life of a Don","Don Toliver Love Sick","Don Toliver Hardstone Psycho","Don Toliver Octane","Gorillaz Plastic Beach","The Weeknd After Hours","Pink Floyd Wish You Were Here","Tame Impala Currents","Kanye West Graduation","Kendrick Lamar DAMN","Daft Punk Random Access Memories","Frank Ocean Blonde"]
for name in albums {
  autoreleasepool {
    var c = URLComponents(string: "https://itunes.apple.com/search")!
    c.queryItems = [.init(name:"term",value:name),.init(name:"entity",value:"album"),.init(name:"limit",value:"1"),.init(name:"country",value:"us")]
    guard let d = try? Data(contentsOf: c.url!), let j = try? JSONSerialization.jsonObject(with: d) as? [String:Any], let r = (j["results"] as? [[String:Any]])?.first,
      let a = r["artworkUrl100"] as? String, let u = URL(string: a.replacingOccurrences(of: "100x100", with: "2000x2000")), let data = try? Data(contentsOf: u),
      let img = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print("ALBUM", name, "introuvable"); return }
    let s = min(img.width, 2000), ctx = CGContext(data:nil,width:s,height:s,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high; ctx.draw(img,in:CGRect(x:0,y:0,width:s,height:s))
    let jpg = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using:.png,properties:[:])!
    try! jpg.write(to: URL(fileURLWithPath: "out/\(albums.firstIndex(of:name)!+100).png"))
  }
}
