import Foundation

/// Rock Corpus statistics exported by corpus/rock_corpus_stats.py (tonic-relative, root pc : triad class).
struct CorpusModel {
    struct Side { var uni: [String: Int]; var big: [String: [String: Int]]; var songs: Int }
    var major: Side; var minor: Side
    static func load(_ path: String, annotator: String = "dt") -> CorpusModel? {
        guard let d = FileManager.default.contents(atPath: path),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let a = j[annotator] as? [String: Any] else { return nil }
        func side(_ k: String) -> Side {
            let s = a[k] as! [String: Any]
            let uni = (s["uni"] as! [String: Any]).mapValues { ($0 as! NSNumber).intValue }
            let big = (s["big"] as! [String: Any]).mapValues { ($0 as! [String: Any]).mapValues { ($0 as! NSNumber).intValue } }
            return Side(uni: uni, big: big, songs: (s["songs"] as! NSNumber).intValue)
        }
        return CorpusModel(major: side("major"), minor: side("minor"))
    }
    func side(minorKey: Bool) -> Side { minorKey ? minor : major }
}
func rcFromKey(_ k: String) -> RC {
    let p = k.split(separator: ":"); return RC(pc: Int(p[0])!, q: String(p[1]))
}
