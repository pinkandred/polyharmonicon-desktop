import Foundation
import PolyharmoniconCore

// WAVE lab. Subcommands (write into <outdir>, default results):
//   wave-lab tables        factory table audit
let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "help"
let outDir = args.count > 2 ? args[2] : "results"
let rep = Report(outDir)
switch cmd {
case "mip": runMip(rep); rep.save("mip.txt")
case "interp": runInterp(rep); rep.save("interp.txt")
case "scan": runScan(rep); runPhase(rep); runLoudness(rep); rep.save("scan.txt")
case "voice": runVoice(rep); runHighNotes(rep); rep.save("voice.txt")
case "mod": runMod(rep); rep.save("mod.txt")
case "velocity": runVelocity(rep); rep.save("velocity.txt")
case "robust": runRobust(rep); rep.save("robust.txt")
case "bench": runBenchWave(rep); rep.save("bench.txt")
case "classichash": print(classicHash())
case "listen": runListen(raw: outDir, out: args.count > 3 ? args[3] : "listen")
case "scanrender": runScanRender(outDir)
case "takes": runScan(outDir)
case "tables": runTables(rep); runWaveSet(rep); rep.save("tables.txt")
default: print("usage: wave-lab tables|… <outdir>")
}
