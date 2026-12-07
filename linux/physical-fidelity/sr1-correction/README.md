# SR-1 corrective pass

Screenshots, runtime snapshots, logs and pre-edit backups named below are local validation evidence excluded from source control. Production visual assets and reusable tests are preserved in the repository.

This pass changes only the deck's reel artwork, reel diameter/spacing, and tape routing. Header, meters, transport, controls, actions and the rest of the application retain their pre-pass source. `baseline.json` and the `.before` files record the starting working tree, including the user's existing changes.

The two `sr1-supplied-reel-*.png` assets are byte-identical copies of the supplied original reel PNGs, retaining transparency, brass finish, tape packs and hubs. `sr1-supplied-tape.png` is an unmodified 4×10 material sample from the tape band in the supplied kit, at (204,620). Source paths and hashes are recorded in `assets.json`; no new generated artwork was used.

Reel canvas diameter is 46% of deck width (previously 49%); including the supplied sprite margins, the visible discs are roughly 17% smaller. Their center spacing is 52% of deck width (previously 49%), leaving a clear gap. Both retain the existing frame-driven rotation and speed bindings; the alternate supplied right reel already has its own opening orientation.

Tape runs follow straight outer tangents to the existing guide rollers, wrap around their rims and continue behind the existing head. Textured native image strips replace the bowed Canvas strokes, and remain mounted during start/stop. Small Shape arcs complete the wrap around the rollers; existing roller sprites occlude their inner edges.

Focused proof: `linux/tests/ui_physical.qml` verifies supplied sprite loading, spacing, rotation, 15/30 IPS, tape visibility during idle/run/stop and live VU response on software and GPU renderers. Desktop tape/STRUM and responsive checks pass. Real Linux-window captures cover idle, running, a subsequent running frame and stopped states. The complete existing `linux/check.sh` was also invoked; its result is recorded in `checks.txt`.

`before.png` / `after.png` show the full application; `after-detail.png` shows the corrected transport. Native captures demonstrate the actual Linux window rather than a replacement UI image.
