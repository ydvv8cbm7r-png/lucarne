import AppKit
func code(_ s: String) -> OSType { s.utf8.reduce(0) { $0 << 8 + OSType($1) } }
func prop(_ c: String, of o: NSAppleEventDescriptor) -> NSAppleEventDescriptor { spec(want: "prop", form: "prop", data: .init(typeCode: code(c)), of: o) }
func spec(want: String, form: String, data: NSAppleEventDescriptor, of o: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
  let r = NSAppleEventDescriptor.record()
  r.setDescriptor(.init(typeCode: code(want)), forKeyword: code("want")); r.setDescriptor(.init(enumCode: code(form)), forKeyword: code("form"))
  r.setDescriptor(data, forKeyword: code("seld")); r.setDescriptor(o, forKeyword: code("from"))
  return r.coerce(toDescriptorType: code("obj "))!
}
func get(_ o: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
  let e = NSAppleEventDescriptor(eventClass: code("core"), eventID: code("getd"), targetDescriptor: .init(bundleIdentifier: "com.apple.Music"), returnID: -1, transactionID: 0)
  e.setParam(o, forKeyword: code("----"))
  do { let r = try e.sendEvent(options: [.waitForReply, .neverInteract], timeout: 4); if let n = r.paramDescriptor(forKeyword: code("errn")), n.int32Value != 0 { print("Q erreur", n.int32Value); return nil }; return r.paramDescriptor(forKeyword: code("----")) } catch { print("Q envoi", error); return nil }
}
let s = DispatchSemaphore(value: 0)
Thread.detachNewThread {
  let t = prop("pTrk", of: .null())
  for _ in 0..<3 { let a = Date(); let n = get(prop("pnam", of: t))?.stringValue; let b = Date()
    let d = get(prop("pRaw", of: spec(want: "cArt", form: "indx", data: .init(int32: 1), of: t)))
    print("Q nom", n ?? "nil", "| pochette", d?.data.count ?? -1, "type", d.map { String(format: "%08x", $0.descriptorType) } ?? "-", "image", d.flatMap { NSImage(data: $0.data) }?.size ?? .zero, String(format: "%.3f s puis %.3f s", b.timeIntervalSince(a), Date().timeIntervalSince(b))) }
  s.signal()
}
s.wait()
