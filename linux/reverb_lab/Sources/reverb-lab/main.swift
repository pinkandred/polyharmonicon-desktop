import Foundation
import PolyharmoniconCore

// REVERB lab. Subcommands (write into <outdir>, default results):
//   reverb-lab ir        impulse-response measurements of every engine at its defaults
let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "help"
let outDir = args.count > 2 ? args[2] : "results"
let rep = Report(outDir)
switch cmd {
case "ir":
    let sel = args.count > 3 ? args[3].split(separator: ",").map(String.init) : nil
    runIR(rep, only: sel.map { s in allEngines.filter { s.contains($0.mode) } }); rep.save(sel == nil ? "ir.txt" : "ir_part.txt")
case "peek": runPeek(args[2], ms: Double(args[3]) ?? 60)
case "levels": runLevels(rep); rep.save("levels.txt")
case "stab": runStability(rep); rep.save("stability.txt")
case "spring": runSpring(rep); rep.save("spring.txt")
case "shimmer": runShimmer(rep); runShifterAlone(rep); rep.save("shimmer.txt")
case "shifter": runShifterAlone(rep)
case "disp": runPlateDispersion(rep); rep.save("dispersion.txt")
case "materials": exportMaterials(outDir)
case "sources": runSources(rep, writeAudio: true); rep.save("sources.txt")
case "bench": runBench(rep); rep.save("bench.txt")
case "sr": runSampleRates(rep); rep.save("samplerate.txt")
case "classichash": for (m, h) in classicHashes() { print(m, String(h, radix: 16)) }
case "mod": runModulation(rep); rep.save("modulation.txt")
case "sweeps": runSweeps(rep); rep.save("sweeps.txt")
case "dampdbg": runDebugDamp()
case "listen": runListen(out: args.count > 2 ? args[2] : "listen", stems: args.count > 3 ? args[3] : "stems")
case "noalloc": runNoAlloc(rep); rep.save("noalloc.txt")
default: print("usage: reverb-lab ir|… <outdir>")
}
