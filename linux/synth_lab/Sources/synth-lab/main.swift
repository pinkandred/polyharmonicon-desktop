import Foundation
import PolyharmoniconCore

// Synth lab. Subcommands (all write into <outdir>):
//   synth-lab moogsaw <outdir>     analyse the real Moog sawtooth recordings in reference/
let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "help"
let outDir = args.count > 2 ? args[2] : "results"
switch cmd {
case "moogsaw": runMoogSaw(outDir); runSawSignature(outDir); runSawDroop(outDir)
case "simd": let c = simdCost(); print(String(format: "two chains: SIMD2 %.1f ns, two scalar %.1f ns per internal sample", c.pair, c.scalarPair))
case "ladders": runLadderLab(outDir)
case "osc": runOscLab(outDir)
case "selfosc": runSelfOscFit(outDir)
case "voice": runVoiceLab(outDir)
case "bench": runBench(outDir)
case "filterlevel": runFilterLevel(outDir)
case "scan": runScan(outDir)
case "listen": runListen(raw: outDir, out: args.count > 3 ? args[3] : "listen")
case "legacycost": print(String(format: "legacy SUB chain: %.1f ns per output sample", legacyChainCost()))
default: print("usage: synth-lab moogsaw|… <outdir>")
}
