import AppKit
import Foundation
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let state = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("dormant.json"))) as! [String: Any]
let geom = (state["_items"] as! [String: [Any]])["strumSlot"]!
let win = state["_win"] as! [Double]
func load(_ name: String) -> NSBitmapImageRep { NSBitmapImageRep(data: try! Data(contentsOf: dir.appendingPathComponent(name + ".png")))! }
let base = load("dormant")
let scale = Double(base.pixelsWide) / win[0]
let x = Int((geom[0] as! Double) * scale) + 5
let y = Int((geom[1] as! Double) * scale) + 5
let w = Int((geom[2] as! Double) * scale) - 10
let h = Int((geom[3] as! Double) * scale) - 10
var lines = [String]()
for name in ["dormant_later", "initial", "contact", "stationary", "slow", "note_rise", "note_bloom", "fast", "reversal", "dissipate", "retouch", "repeated", "released", "rapid_released", "hold_released"] {
    let img = load(name)
    var changed = 0
    var brightest = 0.0
    for py in y..<(y+h) { for px in x..<(x+w) {
        if base.colorAt(x: px, y: py)! != img.colorAt(x: px, y: py)! { changed += 1 }
        let c = img.colorAt(x: px, y: py)!.usingColorSpace(.deviceRGB)!
        brightest = max(brightest, 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent)
    } }
    if ["dormant_later", "released", "rapid_released", "hold_released"].contains(name) { precondition(changed == 0, "Persistent optical illumination: \(name)") }
    else { precondition(changed > 0, "Missing optical illumination: \(name)") }
    if ["contact", "stationary", "note_bloom"].contains(name) {
        precondition(brightest > 0.68, "Weak optical core: \(name)")
    }
    lines.append("\(name): \(changed) changed STRUM pixels; peak luminance \(String(format: "%.3f", brightest))")
    let rect = CGRect(x: x, y: y, width: w, height: h)
    let crop = NSBitmapImageRep(cgImage: img.cgImage!.cropping(to: rect)!)
    try crop.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name + "-strip.png"))
}
let result = "PASS identical dormant pixels before/after release, rapid taps and HOLD; visible optical illumination throughout active cycle\n" + lines.joined(separator: "\n")
print(result)
try result.write(to: dir.appendingPathComponent("pixel-checks.txt"), atomically: true, encoding: .utf8)
