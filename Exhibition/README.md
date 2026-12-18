# Exhibition

![Thumbnail](thumbnail.png)

## Exhibited at

**Spatial Computing & IoT Exhibition** — Thursday, December 3, 2026, 14:30–16:30, Apple Developer Academy @ POSTECH (NURI-LAB)
Individual project · Nov–Dec 2026 · Advisor: Judy Minji Lee, Tech Mentor
Website: https://spatial-iot-exhibition.vercel.app/ · Poster: [poster.jpg](poster.jpg)

<img src="poster.jpg" alt="Spatial Computing & IoT Exhibition poster" width="360">

### At the exhibition

**Shown.** Spatial Computing & IoT Exhibition, Apple Developer Academy @ POSTECH (NURI-LAB), Dec 3, 2026. I ran one-visitor demos for the full two-hour session, and more people walked in than had booked.

**Observations.** I watched each visitor. People decorated the tree the way they would a real one, and they enjoyed it. Visitors told me that hanging the ornaments by hand, and changing the lights and the snow themselves, felt convincingly real.

> "The coolest piece in the exhibition."
> — A visitor, Spatial Computing & IoT Exhibition, Dec 3, 2026 (translated from Korean)

<p>
<img src="photos/visitor-putting-on-headset.jpg" alt="A visitor putting on Apple Vision Pro while I guide the demo" width="32.5%">
<img src="photos/visitor-in-garden.jpg" alt="A visitor reaching into the conservatory in Apple Vision Pro, with the live view on a monitor" width="32.5%">
<img src="photos/visitor-at-station.jpg" alt="A visitor trying the work at the exhibition station" width="32.5%">
</p>
<p>
<img src="photos/certificate.jpg" alt="Receiving the certificate of participation at the Spatial Computing Exhibition 2026" width="68%">
<img src="photos/venue-poster.jpg" alt="Exhibition signage at NURI-LAB" width="29%">
</p>

### More views

<p>
<img src="tree-fountain.png" alt="The decorated tree and fountain on a snowy night" width="49%">
<img src="fountain-tree-night.png" alt="The fountain and Christmas tree under the glass dome" width="49%">
</p>

## Title

**Maison Botanique: Noël Under Glass**

## In one line

An immersive spatial work in which visitors walk into a lit glass conservatory on a snowy Christmas Eve.

## About the work

Snow falls beyond the glass dome. Outside lies a still, cold winter night; inside, a conservatory glows with thousands of warm bulbs among poinsettias, hellebores and cypress trees. Visitors stand in the entrance vestibule and enter the space facing a lit Christmas tree across the fountain.

The work aims for realistic simulation rather than fantasy. Every light comes from a source that could really exist — incandescent bulbs, candles, moonlight, lamp posts — and snow falls only outside the glass. Visitors pick up ornaments, gifts, lanterns and wreaths with their hands and place them wherever they like to make their own Christmas, and they can change the brightness of the lights and the character of the snowfall, from slow, gentle flakes to a swirling flurry. The night sky shows the real phase of the moon on the day of the visit, and the moonlight grows brighter as the moon fills; and a countdown to Christmas based on the actual time sits at the edge of view. The sound of the fountain and music-box carols fills the space.

The work began with the Christmas decorations that light up city department-store lobbies, and carries that warmth to a quieter place: a conservatory on a winter night. The glass wall where the cold outside meets the warmth inside — and the coziness felt at that boundary — is the feeling this work hopes to convey.

## How to experience it

1. Put on Apple Vision Pro, launch the app and tap "Show Immersive Space".
2. Use the panel at your front right to adjust the lights, snow and decorations. The panel follows you as you move; drag the handle under it to place it wherever is comfortable.
3. In the "Decor" tab, take out an ornament or gift, pinch it with two fingers and move it wherever you like. Ornaments released near the tree hang on the closest branch; gifts and lanterns settle on the floor beneath it.
4. Tap "To tree" to move in front of the tree without walking, and "To entrance" to return. Walking in a headset is a burden for first-time users, and walking safely needs a wide, empty, flat floor, which the exhibition space could not provide. User testing also showed that moving quickly through the conservatory could crash the app, because it was running close to the headset's memory limit. So the exhibition version uses less memory and is designed to be enjoyed from one spot.

## Details

| Item | Detail |
|---|---|
| Format | Immersive spatial computing work (Apple Vision Pro, visionOS) |
| Tools | SwiftUI · RealityKit · ARKit, Blender, Tripo AI (3D asset generation), Claude Code (AI coding collaborator), Figma (HUD design) |
| Live data | time.apple.com (time), moon phase calculated from the date |
| Languages | English, Korean (follows the device language) |
| Duration | Free viewing (5–10 minutes recommended) |

## Files

- `thumbnail.png` — 16:9 thumbnail (1920×1080)
- `thumbnail_square.png` — square thumbnail (1080×1080)
- `tree-fountain.png` — the decorated tree and fountain (1920×1080)
- `fountain-tree-night.png` — the fountain and tree under the glass dome (1920×1080)
- `poster.jpg` — exhibition poster
- `photos/` — photos from the exhibition day (resized, location data removed)
