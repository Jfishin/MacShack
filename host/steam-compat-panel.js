// MacShack Play's settings on a Windows game's Properties > Compatibility page in Steam. One function expression:
// host/ShackSteamWeb.m puts it into Steam's script and calls it with the page's props (e.details: the game), Steam's
// JSX runtime, Steam's field components (c.XY a section, c.Vb a dropdown, c.y4 a toggle; each field shows its
// `description` under its label) and what only MacShack knows (facts.sizes: this screen's sizes, facts.hz: its rate).
// As in NotProton's panel, each setting is a KEY=VALUE token in the game's launch options and nothing else: a setting
// at its default has no token, and whatever else is in the launch options stays. play/PlayOptions.m reads the tokens.
// Local Games shows the same panel: host/PlayPanel.swift runs this function with stand-ins for Steam's pieces.
// Check: node host/probe/test_compat_panel.js
function (e, jsx, c, facts) {
  const game = e.details, options = game.strLaunchOptions || "";
  // A Mac game with no compatibility tool chosen has nothing to set here (NotProton's rule).
  if (game.unAppID < 2147483648 && (game.vecPlatforms || []).indexOf("osx") >= 0 && !game.strCompatToolName) return null;

  // Settings that belong to one of the two engines show only with it: DXMT's (upscaling, frame generation, an NVIDIA
  // card by its own means) do nothing on Apple's D3DMetal (ShackSteamPlayToolD3DM), and DLSS works only there.
  const d3dMetal = game.strCompatToolName === "macshack_proton_d3dm";

  const get = key => {
    const token = options.split(" ").find(x => x.indexOf(key + "=") === 0);
    return token ? token.slice(key.length + 1) : "";
  };
  // pairs: [key, value]; an empty value takes the token away.
  const set = pairs => {
    const kept = options.split(" ").filter(x => x && !pairs.some(p => x.indexOf(p[0] + "=") === 0));
    const added = pairs.filter(p => p[1]).map(p => p[0] + "=" + p[1]);
    SteamClient.Apps.SetAppLaunchOptions(game.unAppID, added.concat(kept).join(" "));
  };
  const choice = (data, label) => ({data: data, label: label});
  const pick = (key, label, note, choices) => jsx.jsx(c.Vb, {
    label: label, description: note, rgOptions: choices, selectedOption: get(key), onChange: v => set([[key, v.data]]),
  }, key);
  const flip = (key, label, note) => jsx.jsx(c.y4, {
    label: label, description: note, checked: get(key) === "1", onChange: on => set([[key, on ? "1" : ""]]),
  }, key);

  const sizes = [choice("", "Automatic (this screen's shape)")].concat(facts.sizes || [],
    ["960x540", "1280x720", "1600x900", "1920x1080", "2560x1440"].map(s => choice(s, s.replace("x", " x ") + " (16:9)")),
    ["640x480", "800x600", "1024x768", "1280x960"].map(s => choice(s, s.replace("x", " x ") + " (4:3)")));
  const size = get("MACSHACK_SCREEN");
  if (size && !sizes.some(s => s.data === size)) sizes.push(choice(size, size.replace("x", " x ") + " (typed)"));

  const hz = facts.hz || 60;
  const rates = [choice("30", "30"), hz >= 120 && choice("40", "40"), choice("", "60"), hz > 60 && choice("max", String(hz)),
                 choice("uncapped", "Uncapped")].filter(Boolean);

  // MetalFX is NotProton's two tokens: DXMT's switch and its factor.
  const factor = "d3d11.metalSpatialUpscaleFactor=", dxmt = get("DXMT_CONFIG");
  const upscale = get("DXMT_METALFX_SPATIAL_SWAPCHAIN") === "1" ? (dxmt.indexOf(factor) === 0 ? dxmt.slice(factor.length) : "2.0") : "";

  return jsx.jsxs(jsx.Fragment, {children: [
    jsx.jsxs(c.XY, {label: "MacShack Play: display", children: [
      pick("MACSHACK_SCREEN", "Resolution",
           "The screen size the game is given. Automatic matches this screen's shape; 16:9 and 4:3 show bars unless Scaling covers them.", sizes),
      pick("MACSHACK_SCALING", "Scaling",
           "Fit shows the whole picture, with bars if its shape differs. Fill crops the edges to cover the screen. Stretch covers it by distorting.",
           [choice("", "Fit"), choice("fill", "Fill"), choice("stretch", "Stretch")]),
      pick("MACSHACK_FPS", "FPS limit",
           "Caps the game's frame rate. Lower rates save battery and heat; 40 and anything above 60 need a 120 Hz screen.", rates),
      d3dMetal && flip("D3DM_ENABLE_METALFX", "DLSS through MetalFX (experimental)",
           "For games with DLSS: the game sees an NVIDIA card, and Apple's MetalFX does the upscaling. Turn DLSS on in the game's own settings too."),
      !d3dMetal && jsx.jsx(c.Vb, {
        label: "MetalFX upscaling",
        description: "The game draws smaller and the picture is scaled up, for speed. Direct3D 11 and 12 games.",
        rgOptions: [choice("", "Off"), choice("1.5", "1.5x"), choice("2.0", "2x")], selectedOption: upscale,
        onChange: v => set([["DXMT_METALFX_SPATIAL_SWAPCHAIN", v.data ? "1" : ""], ["DXMT_CONFIG", v.data ? factor + v.data : ""]]),
      }, "metalfx"),
      !d3dMetal && flip("MADEIRA_FRAMEGEN", "Frame generation (experimental)",
           "Adds generated frames between the game's own. The FPS limit is ignored while it is on."),
      flip("MTL_HUD_ENABLED", "Metal HUD", "Apple's performance overlay: frame rate, frame time and memory."),
    ].filter(Boolean)}, "display"),
    jsx.jsxs(c.XY, {label: "MacShack Play: compatibility", children: [
      pick("MACSHACK_SYNC", "Sync engine",
           "How the game's threads wait for each other. Fastsync is the fastest; try Madsync or Wine standard if a game hangs or stutters.",
           [choice("", "Fastsync"), choice("madsync", "Madsync"), choice("wine", "Wine standard")]),
      flip("MADEIRA_FASTSYNC_SEM", "Fast semaphore waits (experimental)", "A quicker path for one kind of wait. Works with Fastsync only."),
      pick("FEX_X87REDUCEDPRECISION", "x87 precision",
           "The floating-point maths of older and 32-bit games. Reduced is faster; Full is exact and can fix odd physics or animation.",
           [choice("", "Automatic"), choice("1", "Reduced (faster)"), choice("0", "Full (accurate)")]),
      flip("MADEIRA_FEX_AVX", "AVX and AVX2", "Tells the game the processor has AVX and AVX2. Some games will not start without it; it can run slower."),
      pick("MADEIRA_CPU_COUNT", "CPU cores reported",
           "How many processor cores the game sees. Fewer can help old games that misbehave with many.",
           [choice("", "Automatic"), choice("1", "1"), choice("2", "2"), choice("4", "4"), choice("6", "6")]),
      !d3dMetal && flip("MACSHACK_NVIDIA", "Report an NVIDIA GPU",
           "The game sees an NVIDIA graphics card. For games that refuse Apple's. DLSS itself needs the D3DMetal engine."),
      flip("MACSHACK_OLDNVIDIA", "Older NVIDIA card (Direct3D 9)",
           "Direct3D 9 games see a GeForce 7900 GS. For Fallout 3, Fallout: New Vegas and others of that age that crash or refuse to start."),
      pick("MADEIRA_D3D9", "Direct3D 9",
           "What draws Direct3D 9 games. Native is quicker for some 32-bit games; Wine is slower and can fix a wrong picture.",
           [choice("", "Automatic"), choice("native", "Native (32-bit games)"), choice("wined3d", "Wine")]),
      pick("DXMT_D9_ANISO_LIMIT", "Direct3D 9 texture filtering",
           "The most anisotropic filtering a Direct3D 9 game may use. Less is faster and blurs textures seen at an angle.",
           [choice("", "The game's choice"), choice("1", "Off"), choice("2", "2x"), choice("4", "4x"), choice("8", "8x")]),
      flip("MADEIRA_WINE_VCRT", "Wine's C++ runtime", "Uses Wine's msvcp and vcruntime files in place of the game's. For errors that name one of them."),
      flip("MADEIRA_JAPANESE", "Japanese locale", "For Japanese games whose text shows as squares or gibberish, or that do not start."),
      pick("MADEIRA_AUDIO_LEAD_MS", "Sound buffer",
           "More fixes sound that crackles; it then lags a little behind the picture.",
           [choice("", "Normal"), choice("100", "100 ms"), choice("150", "150 ms"), choice("200", "200 ms"), choice("300", "300 ms")]),
      pick("MADEIRA_REAL_SUSPEND", "Pause threads fully",
           "How the game's threads are stopped while memory is cleaned up. Automatic turns it on for Unity IL2CPP games; change it if a game freezes.",
           [choice("", "Automatic"), choice("1", "On"), choice("0", "Off")]),
      flip("MACSHACK_BIGRESERVE", "Large memory reservations",
           "Lets the game set aside very large blocks of memory. For games that fail at start asking for more than is free."),
      pick("MACSHACK_VRAM", "Graphics memory",
           "How much the game is told it may use for its picture. Less leaves more memory free but can blur textures. Automatic is 2 GB for a game on an external drive.",
           [choice("", "Automatic"), choice("1024", "1 GB"), choice("2048", "2 GB"), choice("3072", "3 GB"), choice("4096", "4 GB")]),
      pick("MACSHACK_SWAP", "Memory swap",
           "Keeps part of the game's memory in a file on this device. For games that run out of memory or lose their external drive; it can make them slower. Automatic turns it on after a game lost its drive twice.",
           [choice("", "Automatic"), choice("0", "Off"), choice("4096", "4 GB"), choice("8192", "8 GB")]),
    ].filter(Boolean)}, "compatibility"),
    jsx.jsxs(c.XY, {label: "MacShack Play: controls", children: [
      flip("MADEIRA_DINPUT_PAD", "Controller as DirectInput",
           "Also shows the controller to the game as a DirectInput pad. For games that do not react to a controller."),
    ]}, "controls"),
  ]});
}
