import Foundation
import PolyharmoniconCore

// GRANULAR lab. Subcommands (write into <outdir>, default results):
//   granular-lab audit      measurements of the existing (CLASSIC) granular engine
let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "help"
let outDir = args.count > 2 ? args[2] : "results"
let rep = Report(outDir)
switch cmd {
case "audit": runClassicAudit(rep); rep.save("classic_audit.txt")
case "quick": runQuick(rep)
case "diag": runDiag(rep)
case "diag2": runDiag2(rep)
case "expA": expPitch(rep); expDensity(rep); expStability(rep); expFormant(rep); expLevel(rep); rep.save("q_expA.txt")
case "expB": expWindows(rep); expInterp(rep); expStereo(rep); expOnset(rep); expVoices(rep); rep.save("q_expB.txt")
case "expC": expTiming(rep); expExpression(rep); expLive(rep); expRobust(rep); expDeterminism(rep); expGrainTimbre(rep); expKnobMotion(rep); expSnap(rep); expPeaks(rep); expBench(rep); rep.save("q_expC.txt")
case "classichash": print(classicHash())
case "width": expWidthStatic(rep)
case "materials": exportMaterials(outDir)
case "listen": runListen(raw: outDir, out: args.count > 3 ? args[3] : "listen")
case "expD": expMaterials(rep); rep.save("q_expD.txt")
default: print("usage: granular-lab audit|… <outdir>")
}
