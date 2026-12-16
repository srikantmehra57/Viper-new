# Viper interface guide

Viper uses a dark SwiftUI workspace built on a quiet, stepped tonal surface hierarchy (`paper` → `canvas` → `surface`, with recessed `well` fields and `elevated` active segments). Keep text, charts and row content on their parent surface, and avoid nesting framed boxes inside framed boxes. The capacity dial measures the available fraction of the selected volume and stays unlit when that reading is missing.

## Window and navigation

The default window is 1180 × 800 points. At 960 × 680 the borderless 212-point sidebar sits directly on the `paper` window shell, clears the macOS traffic-light window controls cleanly at the top, and still shows every destination. `SectionPage` uses the same `PageHeading` and 32-point horizontal insets as detailed lists. It keeps the title visible and lets the body scroll if it needs more room. `PageContainer` limits detailed lists to 960 points with a 32-point horizontal inset. Use `PageMetrics` for these insets, section spacing, and the 18-point workspace, 16-point card, 12-point notice, and 10-point control radii.

Use `Page.displayName` in the interface. The underlying page identifiers stay stable for navigation and accessibility automation. Quick tools also accepts older search terms such as “Storage” and “Memory”.

| Shortcut | Action |
| --- | --- |
| ⌘K | Search Quick tools |
| ⇧⌘P | Pin or unpin the selected tool while searching |
| ⇧⌘M | Start a Smart Care scan |
| ⌘O | Choose a folder |
| ⌘R | Scan the selected folder |
| ⌘[ | Return from details |
| ⌘, | Open Settings |

## Color and type

Use the semantic values in [Theme.swift](../Sources/Viper/DesignSystem/Theme.swift). The same palette applies to the menu bar panel and sheets. Previous theme preferences remain decodable.

| Token | Value | Use |
| --- | --- | --- |
| `paper`, `canvas`, `surface` | #08090B, #0F1012, #16181C | Window shell, workspace, cards |
| `well`, `elevated` | #0B0C0E, #22252B | Recessed fields/tracks, active segments |
| `ink`, `muted`, `faint` | #F6F7FA, #AFB2BA, #9397A1 | Primary text, supporting text, units |
| `action`, `ink` | #1862CF, #F6F7FA | Primary action tint and bright text |
| `blue`, `beam` | #94C2FF, #3983FF | Selection, focus, progress and light |
| `mint`, `yellow`, `peach` | #85DCBC, #FFCE87, #FF999C | Success, caution and failure with text or symbols |

Switzer uses 35-point display, 29-point page, 23-point sheet, 16-point section and 14-point row headings. Body copy uses 13 points and captions use 12. Keep SF Symbols and monospaced command output in system fonts. `BigFigure` emphasizes the whole number while keeping fractions and units legible.

## Interactions

- Use `ViperButtonStyle` for all standalone commands. `ControlMetrics` defines 36-point standard and 30-point compact heights and an 8-point gap. Put the action label inside its capsule. Reserve symbols alone for familiar utilities with accessibility labels. Use compact secondary buttons for page-heading and section-header utilities, and a single tinted primary action for the main call to action.
- Use `LiftButton` for a read-only check. Clicking the labeled button, activating the button with assistive technology, and lifting at least 52 points start the same action. A shorter drag or release more than 60 points to either side cancels it.
- Use labeled buttons for changes. Keep review, consent, and operation checks in the model. Preserve an independent way to open each row when its checkbox is off.
- Use the shared 140 ms hover, 200 ms selection, and 240 ms transition timings. Reduce Motion keeps the lift target stationary and removes its travel animation.
- Use native macOS menus, panels, Quick Look and alerts for system interactions. Use Viper's shared controls for search, filters, sections, progress and app-owned review sheets.

## Visual checks

Run `VIPER_SNAPSHOT_DIR="$PWD/.build/previews" swift test --filter ScreenSnapshotTests` after creating the output directory. The snapshots use sample data. SwiftUI's image renderer uses static surfaces for glass, fields, switches and menus because the renderer cannot composite their native layers. Use the isolated host in `scripts/test-ui.sh` for live interaction and window sizing.
