<picture>
  <source media="(prefers-color-scheme: dark)" srcset="on-dark.svg">
  <img src="on-light.svg" width="240" alt="Caudex">
</picture>

# Caudex visual identity

The [GitHub organization avatar](https://github.com/caudex-workout.png)
is the reference for the sprouting bulb, barbell and roots. The three SVGs
below are the editable masters. Generation works offline and never fetches
the avatar.

- [logo.svg](logo.svg) is the black silhouette traced from the 460 px GitHub
  image with Potrace (threshold 78, turd size 5, optimization tolerance 0.45).
  Use it at 64 px and above. [logo-white.svg](logo-white.svg) is its reverse
  for dark backgrounds and single-ink printing.
- [compact.svg](compact.svg) simplifies the leaves, plates and roots on a
  32-unit grid for 16–63 px. Use it for browser tabs and the app header.
- [wordmark.svg](wordmark.svg) contains outlined Inter Bold lettering
  (Inter Latin 700 from @fontsource/inter 5.2.5, tracked at −0.04 em).
  It needs no installed font. Preserve the outlines and proportions.

## Placement and color

Use [on-light.svg](on-light.svg) on white or pale surfaces and
[on-dark.svg](on-dark.svg) on charcoal. Copy the picture element at the
top of this file for GitHub documentation, adjusting the relative paths.
Allow at least 224 px of width and leave a quarter of the symbol height
clear around the artwork. Avoid shadows, outlines and busy backgrounds.

Follow the browser app's Inter and system sans stack, with bold names,
regular body text and spaced uppercase labels. Use an 8 px spacing grid
with 4 px half steps. Keep interface icons on a 24-unit grid with rounded
joins and roughly 2-unit strokes. Reserve the silhouette for identity.

Use charcoal `#101411` for icon tiles, warm white `#f1efe8` for text
and lime `#c8f135` for emphasis on dark backgrounds. On light surfaces
use charcoal or the app's light-theme accent. The header uses a CSS mask
so its color follows the active theme.

## Distribution

- Upload [social.png](social.png) under GitHub repository settings → Social
  preview. [release.png](release.png) is an evergreen release announcement.
  Both are 1280 × 640. Use the tag command below for a specific release.
- [Browser assets](../examples/browser/) ship with the offline app.
  The header uses mark.svg. Tabs use favicon.svg and a 32 px PNG fallback.
  Apple devices use the opaque 180 px touch icon. The manifest uses 192
  and 512 px icons plus a separate maskable 512 px tile. Its smaller
  silhouette stays within the central 80% diameter circle.
- The npm README references the opaque 192 px tile on GitHub so it works
  on either background without adding files to the package.

## Regeneration

From the repository root, install the existing browser test tools once,
then run the generator. Keep each master as one uncolored path with its
original viewBox. Edit the masters or generator and commit the regenerated
files together. The self-contained exports deliberately inline the paths.

```sh
npm ci --prefix tests/e2e
(cd tests/e2e && npx playwright install chromium)
node brand/generate.mjs
node tests/e2e/run.mjs local offline.spec.mjs
```

Inspect the favicon at 16 and 32 px, check both GitHub themes, and preview
the maskable icon with a circular crop. Chromium and local Arial or its
sans-serif fallback can affect rasterization of the announcement labels.

For a one-off release image, run `node brand/generate.mjs v0.1.0` with
the desired tag. Attach the resulting `brand/caudex-v0.1.0.png` to the
announcement. This leaves the evergreen artwork unchanged.
