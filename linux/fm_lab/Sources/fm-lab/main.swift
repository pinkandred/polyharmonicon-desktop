import Foundation
import PolyharmoniconCore

// FM lab. Subcommands (write into <outdir>, default results):
//   fm-lab math [model]      pure operator + Bessel
let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "help"
let outDir = args.count > 2 ? args[2] : "results"
let models = args.count > 3 ? [Int(args[3]) ?? 0] : [0, 1]
let rep = Report(outDir)
switch cmd {
case "alias": for m in models { runAlias(rep, model: m) }; rep.save("alias.txt")
case "env": for m in models { runEnvelopes(rep, model: m); runVelocity(rep, model: m); runFeedback(rep, model: m) }; rep.save("env.txt")
case "voice": for m in models { runVoiceChecks(rep, model: m) }; rep.save("voice.txt")
case "bench": for m in models { runBench(rep, model: m) }; rep.save("bench.txt")
case "dbgos": debugOS()
case "dbgfb": debugFbScan()
case "tune": runTune(rep); rep.save("tune.txt")
case "dbgfail": debugFails()
case "listen": runListen(raw: outDir, out: args.count > 3 ? args[3] : "listen")
case "classichash": print(classicHash())
case "math": for m in models { runOps(rep, model: m); runBessel(rep, model: m) }; rep.save("math.txt")
default: print("usage: fm-lab math|… <outdir> [model]")
}
