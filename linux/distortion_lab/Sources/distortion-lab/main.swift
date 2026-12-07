import Foundation
import PolyharmoniconCore

let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "help"
let outDir = args.count > 2 ? args[2] : "results"
let rep = Report(cmd == "listen" ? NSTemporaryDirectory() : outDir)
switch cmd {
case "audit": runAudit(rep); rep.save("audit_legacy.txt")
case "alias": runAliasExperiment(rep); rep.save("exp1_alias.txt")
case "tape": runTapeExperiment(rep); rep.save("exp2_tape.txt")
case "dist": runDistExperiment(rep); rep.save("exp3_dist.txt")
case "fuzz": runFuzzExperiment(rep); rep.save("exp4_fuzz.txt")
case "sanity": runSanity(rep)
case "gain": runGain(rep); rep.save("gain_staging.txt")
case "family": runFamilyMeasure(rep); rep.save("family.txt")
case "cpu": runFamilyCPU(rep); rep.save("cpu_family.txt")
case "os": runOversamplingExperiment(rep); rep.save("exp5_oversampling.txt")
case "crush": runCrushMeasure(rep); rep.save("crush.txt")
case "tapesr1": runTapeVsSR1(rep); rep.save("tape_vs_sr1.txt")
case "listen": runListening(outDir, args.count > 3 ? args[3] : "stems", only: args.count > 4 ? args[4] : nil)
case "materials": exportMaterials(outDir)
case "crushdrive": runCrushDriveLoud(rep)
case "noalloc": runNoAlloc(rep); rep.save("noalloc.txt")
case "dbgcrush": debugCrush(rep)
default: print("usage: distortion-lab audit <outdir>")
}
