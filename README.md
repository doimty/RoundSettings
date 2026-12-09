# RoundSettings

Round the Settings app's grouped-table cells — corner radius, side insets and
section spacing, all adjustable from a PreferenceLoader panel.

Original implementation, written from scratch. The rounding mechanism (inset
the row frame, then clip it with a per-position rounded-rect mask) is the
standard card-cell approach; all code, structure, naming and UI here are our
own.

## Features

Settings → RoundSettings:

- **Enabled** — master toggle (default on).
- **Corner radius** — 0–24 pt, default 12. First row rounds the top corners,
  last row the bottom corners, a lone row all four; middle rows stay square
  so each section reads as one continuous card.
- **Side inset** — 0–32 pt, default 10. Pulls the card in from the screen
  edges.
- **Section spacing** — 0–30 pt, default 8. Adds space between groups.

Changes apply immediately; no respring needed.

## How it works

- Filter: `com.apple.Preferences` only. Only grouped tables are styled;
  plain tables pass through untouched.
- `UITableViewCell -setFrame:` insets the row by the side inset (with an
  applied-frame guard so the host handing back the same frame never
  double-insets).
- `UITableViewCell -layoutSubviews` applies a `CAShapeLayer` mask with a
  rounded-rect path per row position, and the same shape to the tap
  highlight. Host corner radii are cleared while the mask owns the shape
  and restored on reuse / disable.
- `PSListController tableView:heightForHeaderInSection:` /
  `tableView:heightForFooterInSection:` add the section spacing. These two
  hooks are installed only if the class actually implements the methods
  (checked with `class_getInstanceMethod`), so a future iOS that moves them
  leaves the feature off instead of collapsing headers.
- Settings are read with `CFPreferences` from `com.doimty.roundsettings`;
  the panel posts `com.doimty.roundsettings/ReloadPrefs` on every change
  and the tweak refreshes visible lists live.

## Build

Theos, iOS 15 deployment target, `arm64 arm64e`. CI builds all three
variants on macos-26 (see `.github/workflows/build.yml`):

- `make package-rootful`
- `make package-rootless`
- `make package-roothide`

## Status

- 1.0.0: first version. On-device verification pending.
