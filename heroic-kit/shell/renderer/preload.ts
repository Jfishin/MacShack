// SPDX-License-Identifier: GPL-3.0-or-later
// MacShack's preload entry (vite.preload.ts): the <webview> stand-in, so React's <webview> elements have their methods
// from the start, then Heroic's own preload (src/preload/index.ts, aliased as heroic-preload), unchanged.
import '../webview/webview-element'
import 'heroic-preload'
