#!/usr/bin/env bash
# Reproduces every number in linux/GENERATIVE_SEQUENCING_RESEARCH.md. Debug build: the lab uses @testable import of the real
# AppState. No audio device (PH_OFFLINE), no listening files. Production code is read, never modified.
set -euo pipefail
cd "$(dirname "$0")"
export XDG_DATA_HOME="$PWD/.build/xdg"
mkdir -p results
swift build --build-system native 2>&1 | grep -E "error|Build complete" || true
BIN=.build/debug/generative-lab
# --- the REAL instrument (AppState.step() driven headlessly, engine event queue tapped) ---
$BIN mutation   > results/audit_mutation.txt
$BIN prob       > results/audit_probability_ratchet.txt
$BIN human      > results/audit_human.txt
$BIN dice       > results/audit_dice.txt
$BIN conditions > results/audit_conditions.txt
$BIN playdir    > results/audit_playdir.txt
$BIN euclid     > results/audit_euclid.txt
$BIN arp        > results/audit_arp.txt
$BIN patterns   > results/audit_patterns_undo.txt
$BIN interplay  > results/audit_interplay.txt
$BIN randomize  > results/audit_randomize_capture.txt
$BIN bench      > results/bench_rig_debug.txt
# --- proposed models (pure Swift, lab only) ---
$BIN modelcheck > results/model_check.txt
$BIN identity   > results/model_identity_curves.txt
$BIN evolution  > results/model_evolution.txt
$BIN canon      > results/model_derived_voices.txt
$BIN generation > results/model_generation.txt
$BIN roles      > results/model_roles_locks.txt
$BIN harmony    > results/model_harmony.txt
$BIN inter      > results/model_inter_track.txt
$BIN groove     > results/model_groove.txt
$BIN longform   > results/model_longform.txt
# release numbers (optional; needs a release build with testing enabled):
#   swift build -c release -Xswiftc -enable-testing --scratch-path ../build/generative_lab_release
#   ../build/generative_lab_release/release/generative-lab benchmodels|benchmut|bench
echo "done: results/*.txt"
