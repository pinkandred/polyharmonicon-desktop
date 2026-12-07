import Foundation

let args = CommandLine.arguments.dropFirst()
let cmd = args.first ?? "all"
let corpusPath = ProcessInfo.processInfo.environment["RC_JSON"] ?? "corpus/rock_corpus_stats.json"
let corpus = CorpusModel.load(corpusPath)
if corpus == nil { print("(corpus JSON not found at \(corpusPath); corpus sections skipped)") }

switch cmd {
case "audit-current": auditCurrent(corpus: corpus)
case "compare": runComparison(corpus: corpus)
case "voice": runVoiceLab()
case "variations": runVariationProbe()
case "walk": runWalks(corpus: corpus)
case "bench": runBench()
case "render": renderListening(into: args.dropFirst().first ?? "results/listening")
case "follow": runFollowLab()
case "quirks": runFollowQuirks()
case "sweep": if let corpus { sweepProposed(corpus: corpus) }
default: auditCurrent(corpus: corpus); runComparison(corpus: corpus)
}
