// Mac check: MacShack Play's settings panel (host/steam-compat-panel.js) reads and writes launch-option tokens.
//   node host/probe/test_compat_panel.js
// Expect `compat panel ok`.
const assert = require("assert"), fs = require("fs"), path = require("path");
const panel = eval("(" + fs.readFileSync(path.join(__dirname, "../steam-compat-panel.js"), "utf8") + ")");
const jsx = {jsx: (type, props, key) => ({type, props, key}), Fragment: "Fragment"};
jsx.jsxs = jsx.jsx;
const c = {XY: "section", Vb: "dropdown", y4: "toggle"};
const facts = {sizes: [{data: "904x680", label: "904 x 680 (this screen, lighter)"}], hz: 120};

let written = null;
global.SteamClient = {Apps: {SetAppLaunchOptions: (id, text) => { written = [id, text]; }}};
const render = (options, more) => panel({details: Object.assign({unAppID: 7, vecPlatforms: ["windows"], strLaunchOptions: options}, more)}, jsx, c, facts);
const fields = tree => tree.props.children.flatMap(section => section.props.children);
const field = (tree, label) => { const f = fields(tree).find(x => x.props.label === label); assert(f, label); return f; };
// Change one setting on a game whose launch options are `options`; the launch options written.
const change = (options, label, value) => {
  written = null;
  const f = field(render(options), label);
  f.props.onChange(f.type === "toggle" ? value : {data: value});
  assert.strictEqual(written[0], 7);
  return written[1];
};

// Drawing writes nothing, and every setting explains itself.
let tree = render("");
assert.strictEqual(written, null);
for (const f of fields(tree)) assert(f.props.label && f.props.description && f.props.description.length > 20, f.props.label);
assert.deepStrictEqual(tree.props.children.map(s => s.props.label), ["MacShack Play: display", "MacShack Play: compatibility", "MacShack Play: controls"]);

// Defaults show with no tokens; the screen's own sizes and rates are offered.
assert.strictEqual(field(tree, "Resolution").props.selectedOption, "");
assert(field(tree, "Resolution").props.rgOptions.some(o => o.data === "904x680"));
assert.deepStrictEqual(field(tree, "FPS limit").props.rgOptions.map(o => o.label), ["30", "40", "60", "120", "Uncapped"]);
assert.deepStrictEqual(panel({details: {unAppID: 7, strLaunchOptions: ""}}, jsx, c, {hz: 60}).props.children[0].props.children[2].props.rgOptions.map(o => o.label),
                       ["30", "60", "Uncapped"]);
assert.strictEqual(field(tree, "Metal HUD").props.checked, false);

// A choice adds its token in front; what the player typed stays; the default takes the token away.
assert.strictEqual(change("-novid", "Resolution", "1280x720"), "MACSHACK_SCREEN=1280x720 -novid");
assert.strictEqual(change("MACSHACK_SCREEN=1280x720 -novid", "Resolution", "800x600"), "MACSHACK_SCREEN=800x600 -novid");
assert.strictEqual(change("MACSHACK_SCREEN=1280x720 -novid", "Resolution", ""), "-novid");
assert.strictEqual(change("-novid MACSHACK_FPS=30", "Metal HUD", true), "MTL_HUD_ENABLED=1 -novid MACSHACK_FPS=30");
assert.strictEqual(change("MTL_HUD_ENABLED=1 -novid", "Metal HUD", false), "-novid");
assert.strictEqual(change("", "Sync engine", "madsync"), "MACSHACK_SYNC=madsync");
assert.strictEqual(change("", "x87 precision", "0"), "FEX_X87REDUCEDPRECISION=0");

// What is set shows as set, a hand-typed size included.
tree = render("MACSHACK_SCREEN=1000x700 MACSHACK_FPS=max MACSHACK_NVIDIA=1 FEX_X87REDUCEDPRECISION=0");
assert.strictEqual(field(tree, "Resolution").props.selectedOption, "1000x700");
assert(field(tree, "Resolution").props.rgOptions.some(o => o.data === "1000x700"));
assert.strictEqual(field(tree, "FPS limit").props.selectedOption, "max");
assert.strictEqual(field(tree, "Report an NVIDIA GPU").props.checked, true);
assert.strictEqual(field(tree, "x87 precision").props.selectedOption, "0");

// MetalFX: NotProton's two tokens, set and cleared together.
assert.strictEqual(change("-w", "MetalFX upscaling", "1.5"), "DXMT_METALFX_SPATIAL_SWAPCHAIN=1 DXMT_CONFIG=d3d11.metalSpatialUpscaleFactor=1.5 -w");
tree = render("DXMT_METALFX_SPATIAL_SWAPCHAIN=1 DXMT_CONFIG=d3d11.metalSpatialUpscaleFactor=1.5");
assert.strictEqual(field(tree, "MetalFX upscaling").props.selectedOption, "1.5");
assert.strictEqual(change("DXMT_METALFX_SPATIAL_SWAPCHAIN=1 DXMT_CONFIG=d3d11.metalSpatialUpscaleFactor=1.5 -w", "MetalFX upscaling", ""), "-w");

// Hidden for a Mac game with no tool chosen; shown once one is, and for a non-Steam shortcut.
assert.strictEqual(render("", {vecPlatforms: ["osx", "windows"]}), null);
assert(render("", {vecPlatforms: ["osx", "windows"], strCompatToolName: "macshack_proton"}));
assert(render("", {vecPlatforms: ["osx"], unAppID: 3000000000}));

console.log("compat panel ok");
