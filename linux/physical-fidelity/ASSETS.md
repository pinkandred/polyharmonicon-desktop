# Physical component assets

Generated with the built-in image_gen tool using the supplied Polyharmonicon reference; no CLI or external image API was used. Every supplied reference was inspected. Components are embedded in the Qt resource bundle and assembled with live QML controls, labels and animation.

Lighting: front-on, warm upper-left. Alpha is retained. ImageMagick only crops transparent margins and downsizes selected production assets. The first knob variant was superseded by the front-on correction below.

| Production file | Live use |
| --- | --- |
| [cream-plate-warm.png](../ui/assets/physical/cream-plate-warm.png) | Corrected warm cream nine-sliced chassis panels; original content geometry retained. |
| [button-material-photo.png](../ui/assets/physical/button-material-photo.png) | Photographed nine-sliced opt-in physical caps; existing signals and hit areas retained. |
| [knob-cap-photo.png](../ui/assets/physical/knob-cap-photo.png) | Photographed rotating encoder cap with live pointer, stationary recess and lighting. |
| [reel-flange-photo.png](../ui/assets/physical/reel-flange-photo.png) | Photographed rotating transparent-window flange over separate wound tape, with stationary hub. |
| [head-mechanism.png](../ui/assets/physical/head-mechanism.png) | Stationary head housing and mounting mechanism with separate animated guide shafts. |

The GPU renderer tints caps with QtQuick.Effects. A native QML fallback keeps the generated pieces visible under Qt's software renderer. Meter faces and tick markings are drawn precisely in QML; the incoming post-tape left/right level channel drives a damped spring needle. Visual calibration is 0 VU at -18 dBFS; this does not alter audio gain or DSP.

## Production prompts

### reel-flange.png

Use case: product-mockup. Production sprite for the actual Polyharmonicon SR-1 QML instrument, NOT a UI screenshot.
Input image is authoritative reference, especially the right-hand SR-1 mechanism.
Generate ONE isolated perfectly circular gold/brushed champagne aluminum tape reel flange, front-on orthographic, exactly matching the left SR-1 reel in the reference: three broad curved triangular windows spaced 120 degrees, broad satin gold flat flange, very fine concentric machining, thin polished outer rim. Windows must be truly transparent so a separately rendered brown tape pack can be seen through them. Center hole transparent, no central black hub (hub is a separate stationary component). No deck, labels, surrounding controls, ground plane, cast shadow outside circle, perspective, tilted ellipse, embellishment or other objects. Circle centered, fills 94 percent of a square image. Warm soft studio lighting from upper left matching reference. Real alpha transparent background and transparent openings. This flange will rotate mechanically in the live app; keep shading subtle and rotationally symmetric.

### head-mechanism.png

Use case: product-mockup. Isolated production component for Polyharmonicon's live SR-1 tape machine. Reference image is authoritative, specifically the small dark green rectangular tape head housing below the two reels at right. Reproduce ONLY that tape head mechanism assembly, perfectly front-on orthographic on genuine transparent background. A wide low rectangular dark petrol enamel head cover with manufactured rounded bevel, tiny brass corner fasteners, subtle crisscross engraved lines and a tiny cream floral emblem at center; dark brown exposed tape crosses behind it; brass mounting brackets extend either side to two circular satin silver/champagne rollers. Small black rubber pinch mechanism below. Width to height ratio about 2.7:1, overall assembly fills image horizontally, centered with margin. Real studio photographed miniature hardware, warm upper-left lighting, soft precise depth and recessed shadows. No reels, deck panel, plaque, lettering, meters or controls. Match material and exact construction shown, no additional decoration.

### knob-cap.png

Use case: product-mockup. Correct this production knob asset to an EXACT FRONT-ON CIRCLE for mechanical rotation in QML. First input is the cap to correct, second is the authoritative Polyharmonicon reference. Keep petrol enamel material and thin champagne beveled rim but remove the perspective: no elliptical face, no lower projecting cylindrical side, no tilted top. Perfect rotationally symmetric circular outer perimeter and circular cap, aligned concentric; narrow black knurled circumference visible uniformly all around. Match small physical knobs of reference, with narrower less flashy gold rim. No indicator or lettering, no cast shadow; alpha transparency outside the circle. Circle centered and fills 92 percent of square. Warm upper-left illumination restrained enough to rotate without light seeming to orbit.

### cream-plate.png (superseded cool variant)

Use case: product-mockup. A single blank physical cream faceplate panel production texture for live Polyharmonicon QML. Reference input authoritative: reproduce the warm off-white/champagne cream enamel metal panels surrounding the instrument. Perfectly front-on flat orthographic rectangular panel, width about twice height, corners only slightly rounded, thin champagne machined raised perimeter bevel, a fine inset manufacturing seam just inside the edge, warm cream satin painted metal interior with EXTREMELY subtle fine manufacturing grain, soft upper-left highlight and bottom-right edge shadow. No grime, rust, scratches, paper, decorative grain or aging. No screws, lettering, controls, holes, logo or other objects. Fill image with panel, 2 percent transparent margin outside. Background truly transparent. Interior mostly uniform so asset can be used as a 9-sliced live panel at different sizes; border details confined to 4 percent edge. Match reference cream, not white, not orange/gold.

### button-cream.png

Use case: product-mockup. Single isolated unmarked physical cream hardware push-button cap for the live Polyharmonicon instrument. Reference is authoritative: reproduce the cream square STOP key in the top transport / right tape transport, with thick injection-molded cap, almost square corner radius, flat warm cream satin enamel upper face, fine inset beveled rim, distinct slightly darker lower side wall, thin upper-left edge highlight. Front-on orthographic. Square centered cap fills 94 percent of square image, alpha transparency outside. No glyph, text, panel, mounting socket, other buttons, external cast shadow or perspective. Small real depth like reference, NOT a pill, domed key, shiny computer keyboard key or rounded web rectangle. Edge features within outer 8 percent because this will be 9-sliced for rectangular buttons. Match reference lighting and warm cream material exactly.

### cream-plate-warm.png

Use case: product-mockup. Edit target is the first image, the existing blank production faceplate asset. Second image is the authoritative Polyharmonicon instrument reference. Correct ONLY its material/color: current plate is too gray/silvery and must become the reference's warm butter-cream enamel, with ivory highlights and a golden cream body (reference header around RGB 225,196,148; bright inner highlight about RGB 240,219,177). It must read painted cream, not silver metal, beige-gray, or bronze. Keep the exact front-on rectangular geometry, fine seams, subtle dimensional bevels, matching upper-left illumination and transparent alpha margin. Reduce the gray/white reflective sheen, keep satin warm cream manufactured material and extremely faint grain. Blank, no logo/text/screws/controls. Border details restricted to outer 4 percent to nine-slice in QML. Production component, not UI screenshot.

Production copy: [cream-plate-warm.png](../ui/assets/physical/cream-plate-warm.png). The live panel adds a faint warm enamel glaze over the interior; no shared color tokens or excluded controls were changed.

The reference flower logos are native vector paths with connected round lobes and a central hub. The exposed tape is a continuous native ribbon with independently moving oxide marks, so starting animation cannot clear the tape.


## Product-photography material pass

Generated with the built-in image_gen tool against the same authoritative concept. Existing component footprints, placement, labels, hit areas, signals, animation mappings and audio behavior are retained. New assets are sibling files; earlier assets remain intact.

| Asset | Physical use |
| --- | --- |
| [wood-rail-photo.png](../ui/assets/physical/wood-rail-photo.png) | Real wood grain and varnished enclosure edge in the existing 14-unit rails. |
| [brass-fastener-photo.png](../ui/assets/physical/brass-fastener-photo.png) | Domed brass head and recessed slot at the existing screw positions. |
| [reel-hub-photo.png](../ui/assets/physical/reel-hub-photo.png) | Stationary machined brass bearing collar and dark lock cap. |
| [button-material-photo.png](../ui/assets/physical/button-material-photo.png) | Nine-sliced cap material on the already opted-in physical keys. |
| [reel-flange-photo.png](../ui/assets/physical/reel-flange-photo.png) | Rotating brass flange with transparent windows over existing tape pack. |
| [knob-cap-photo.png](../ui/assets/physical/knob-cap-photo.png) | Rotating satin enamel cap and fluted rim under a fixed lighting layer. |

### wood-rail-photo.png

Use case: product-mockup. Authoritative reference is the supplied Polyharmonicon concept. Generate a single isolated vertical walnut/amber wood cabinet end rail production asset, absolutely straight-on orthographic, matching the narrow reddish warm walnut enclosure rails on the reference instrument, not a new design. Long narrow rectangular rail at 1:12 ratio: fine restrained lengthwise walnut grain, rounded long-edge bevel, bright warm upper-left edge, deeper dark right edge, subtly varnished real wood specular response, squared ends with tiny corner radius. Real product photography miniature instrument material. No labels, screws, metal, controls, equipment or surrounding surface, no distressed grain. Keep external silhouette rectilinear and precise. True transparent alpha outside, no external cast shadow. Asset must occupy the image height with modest alpha margin. Will be compressed into existing 14-pixel-width rails without changing layout.

Production copy: [wood-rail-photo.png](../ui/assets/physical/wood-rail-photo.png).

### brass-fastener-photo.png

Use case: product-mockup. Generate ONE tiny isolated round brass slotted faceplate screw in perfect front-on orthographic view, directly matching the Polyharmonicon concept's brass fasteners. Real product-photographed shallow domed brass screw, dimensional finely machined round head, restrained warm pale-gold highlights on upper-left bevel, dark precise recessed single straight screwdriver slot at 25 degrees, narrow darker mounting washer recessed behind head. No rust, distressed metal, star/Phillips slot, perspective, panel, labels, cast shadow outside part or additional objects. True transparent background. Circle fills 94 percent of square. Designed to remain readable down to 9 pixels; lighting restrained, manufactured late-1960s studio instrument as exact reference.

Production copy: [brass-fastener-photo.png](../ui/assets/physical/brass-fastener-photo.png).

### reel-hub-photo.png

Use case: product-mockup. One isolated SR-1 reel locking hub production asset directly matching supplied Polyharmonicon reference, front-on orthographic perfect circular silhouette. Concentric substantial satin champagne brass collar with raised rounded bevel and narrow machined inset ring; central black/dark petrol spindle lock cap about half total diameter; three very tiny dark mounting recesses around brass collar 120 degrees apart. Precise product-photography physical depth, soft upper-left warm key light, narrow luminous left rim and dark lower-right wall. No reel flange, tape, background, text, base panel, outside cast shadow or tilted perspective. Authentic alpha transparent outside circle. Fits 94 percent square. This is stationary mounting assembly underneath rotating flanges, preserve rotational concentricity.

Production copy: [reel-hub-photo.png](../ui/assets/physical/reel-hub-photo.png).

### button-material-photo.png

Use case: product-mockup. Authoritative image is Polyharmonicon reference. ONE unmarked isolated cream transport pushbutton cap, perfectly front-on orthographic square, exact reference thick injection-molded squared cap geometry with very small corner rounding. Real product-photography satin warm cream/ivory top, substantial lower side wall, precise narrow chamfer with crisp upper-left highlight, soft darker lower-right bevel, subtle molded material microtexture. Top face nearly flat, not pillow or keycap dome, not decorative vintage. Cap fills 95 percent square with true transparent alpha outside. No text, glyph, frame, switch, control, panel, ground, external cast shadow or other objects. Keep border construction inside outer 8 percent for nine-slicing into the unchanged rectangular live buttons. Surface interior uniform, texture extremely restrained. Match photographic dimensionality of the concept, not a vector icon.

Production copy: [button-material-photo.png](../ui/assets/physical/button-material-photo.png).

### reel-flange-photo.png

Use case: product-mockup. Edit target: first image, the existing isolated reel flange for Polyharmonicon. Authoritative reference: second image, the actual concept. Preserve EXACTLY the current perfect circular silhouette, three window shapes/locations, center opening and all alpha openings. Change only physical material and lighting fidelity: reproduce the reference's substantial satin champagne brass/aluminum reel with real photographed precision machining, a crisp thin raised outer lip, believable metal thickness along window cut edges, finely brushed concentric surface, upper-left warm grazing highlights and lower-right ambient occlusion at bevels. Neutral rotationally stable face illumination because flange rotates in live QML; do not bake a directional cast shadow outside the flange. Less diffuse blurry gold, more sharply manufactured metal, without chrome gleam or new decorations. NO hub, spindle, labels, tape, deck, controls or perspective. Alpha transparent background and holes retained. Front-on orthographic. Circle and window proportions must remain unchanged.

Production copy: [reel-flange-photo.png](../ui/assets/physical/reel-flange-photo.png).

### knob-cap-photo.png

Use case: product-mockup. Edit target: first image, existing circular encoder cap. Authoritative reference: second image, Polyharmonicon concept physical knobs and SR-1 DRIVE. Preserve EXACT circular silhouette, concentric cap, existing narrow champagne rim, dark fluted circumference and alpha. Improve only photographed physical material: rich matte petrol enamel upper disc with very fine satin texture, precision beveled champagne edge, deeper sharply defined dark knurled side wall visible around circumference, convincing manufactured cap thickness and tiny contact occlusion at joins. Restrained upper-left soft key lighting, no glossy glass dome, no elliptical perspective, no exaggerated thick shiny jewelry ring. Rotation-safe nearly symmetric illumination; the live app adds fixed light and shadows. No indicator marking, text, scale, hub, panel, other pieces or external cast shadow. Transparent background retained. Match exact concept hardware material, not invented vintage styling.

Production copy: [knob-cap-photo.png](../ui/assets/physical/knob-cap-photo.png).

## Superseded knob prompt

Use case: product-mockup. One isolated production rotary knob cap for the live Polyharmonicon Linux instrument. Reference image is authoritative: reproduce the small circular coloured physical encoder caps on the central instrument and the dark petrol DRIVE knob on the right SR-1 panel. Perfectly circular front-on orthographic cap, not perspective. Dark muted petrol enamel, flat satin top disc, thin softly polished champagne metal rim, small chamfered edge, narrow fluted dark cylindrical side wall subtly visible around circumference. High precision manufactured physical instrument. Soft warm upper-left studio light. NO pointer marking (live application adds and rotates a pointer separately), NO printed numbers, scale, base, panel, other objects or lettering. Keep centered in square image with 8 percent transparent margin. Real transparent alpha background. NO external cast shadow because application adds stationary lighting/shadows. Subtle nearly rotationally symmetric cap shading suitable for mechanical rotation.
