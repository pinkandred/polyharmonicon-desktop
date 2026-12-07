import Foundation
import PolyharmoniconCore

let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "help"
let outDir = args.count > 2 ? args[2] : "results"
let rep = Report(outDir)
switch cmd {
case "audit": runAudit(rep); rep.save("audit_first_sampler.txt")
case "interp": runInterp(rep); rep.save("interpolation.txt")
case "engine": runEngine(rep); rep.save("engine.txt")
case "listen": runListen(out: outDir, extra: args.count > 3 ? args[3] : "")
default: print("usage: sampler-lab audit|interp|engine|listen <outdir>")
}
