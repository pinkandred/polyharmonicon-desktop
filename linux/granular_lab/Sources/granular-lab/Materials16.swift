import Foundation

/// The six listening materials as 16-bit mono 48 kHz WAVs (what a musician would load), plus their roots in a manifest.
func exportMaterials(_ dir: String) {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    var manifest = ""
    for m in Materials.all {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        let n = m.buf.count
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(48000); u32(96000); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 2))
        for v in m.buf { u16(UInt16(bitPattern: Int16(max(-1, min(1, v)) * 32767))) }
        FileManager.default.createFile(atPath: dir + "/" + m.name + ".wav", contents: d)
        manifest += "\(m.name)  root MIDI \(m.rootMidi)  \(m.about)\n"
    }
    FileManager.default.createFile(atPath: dir + "/materials.txt", contents: manifest.data(using: .utf8))
    print(manifest)
}
