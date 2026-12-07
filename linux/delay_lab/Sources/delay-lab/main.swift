import Foundation
import PolyharmoniconCore

// DELAY lab. Subcommands (write into <outdir>, default results):  delay-lab <cmd> [outdir]
//   tape · multitap · slap · reverse · shifters · chords · purity · pitch · gran · granlevel   per-engine measurements
//   stab · sr · extras                                                                          stability, sample rates, spectra / correlation / aliasing / rejected alternatives
//   bench · noalloc · classichash                                                               CPU, heap allocations, the first engine's fingerprint
//   listen <out> <stems> · materials <out>                                                      the listening set
let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "help"
let outDir = args.count > 2 ? args[2] : "results"
let rep = Report(outDir)
switch cmd {
case "tape": runTape(rep); runTape2(rep); rep.save("tape.txt")
case "multitap": runMultiTap(rep); rep.save("multitap.txt")
case "slap": runSlap(rep); rep.save("slapback.txt")
case "reverse": runReverse(rep); rep.save("reverse.txt")
case "shifters": runShifters(rep); rep.save("shifters.txt")
case "chords": runShifterChords(rep); rep.save("chord_accuracy.txt")
case "purity": runPurity(rep); rep.save("purity.txt")
case "pitch": runPitch(rep); rep.save("pitch.txt")
case "gran": runGranular(rep); rep.save("granular.txt")
case "granlevel": runGranLevel(rep); rep.save("granular_level.txt")
case "audit": runAudit(rep); rep.save("audit_first_delay.txt")
case "stab": runStability(rep); rep.save("stability.txt")
case "sr": runSampleRates(rep); rep.save("samplerate.txt")
case "extras": runExtras(rep); rep.save("extras.txt")
case "bench": runBench(rep); rep.save("bench.txt")
case "noalloc": runNoAlloc(rep); rep.save("noalloc.txt")
case "classichash": for (m, a, b) in classicDelayHashes() { print(m, String(a, radix: 16), String(b, radix: 16)) }
case "listen": runListen(out: args.count > 2 ? args[2] : "listen", stems: args.count > 3 ? args[3] : "stems")
case "materials": exportMaterials(outDir)
default: print("usage: delay-lab tape|multitap|slap|reverse|shifters|chords|purity|pitch|gran|granlevel|stab|sr|extras|bench|noalloc|classichash|listen|materials <outdir>")
}
