// SPDX-License-Identifier: GPL-3.0-or-later
// MacShack Play's settings for a Windows game in Heroic, the same ones Steam's Properties > Compatibility page shows
// (host/steam-compat-panel.js), as data: the sections, their fields and choices, and how each choice is written. Heroic
// keeps them as the game's environment variables (its enviromentOptions), which reach MacShack Play with the game, and
// play/PlayOptions.m reads them as it reads Steam's KEY=VALUE launch options. The rules are Steam's: a setting at its
// default has no variable, a choice puts its variables first, and every other variable stays where it was.
// MacShackPlaySettings.tsx (patches/heroic/0006-macshack-play-settings.patch) draws them in Heroic's own cards.
// Check: heroic-kit/test_shell.sh play-options (its parity test reads steam-compat-panel.js, so the two cannot drift).

export type EnvVar = { key: string; value: string }
export type Choice = { data: string; label: string }
// What only MacShack knows, as window.macshackPlayFacts (host/HeroicView.swift, from ShackSteamWebFacts): this screen's
// sizes and its maximum rate.
export type PlayFacts = { sizes?: Choice[]; hz?: number }
export type PlayField =
  | { kind: 'pick'; key: string; label: string; description: string; choices: Choice[] }
  | { kind: 'flip'; key: string; label: string; description: string }
  | { kind: 'metalfx'; label: string; description: string; choices: Choice[] }
export type PlaySection = { id: 'display' | 'compatibility' | 'controls'; title: string; fields: PlayField[] }

// MetalFX is NotProton's two variables: DXMT's switch and, in DXMT_CONFIG, its factor.
const metalfxSwitch = 'DXMT_METALFX_SPATIAL_SWAPCHAIN'
const metalfxConfig = 'DXMT_CONFIG'
const factor = 'd3d11.metalSpatialUpscaleFactor='

const get = (env: EnvVar[], key: string) => env.find((v) => v.key === key)?.value ?? ''
const choice = (data: string, label: string): Choice => ({ data, label })
const pick = (key: string, label: string, description: string, choices: Choice[]): PlayField => ({
  kind: 'pick',
  key,
  label,
  description,
  choices
})
const flip = (key: string, label: string, description: string): PlayField => ({ kind: 'flip', key, label, description })
const sized = (sizes: string[], shape: string) => sizes.map((s) => choice(s, s.replace('x', ' x ') + ` (${shape})`))

export function playSections(env: EnvVar[], facts: PlayFacts): PlaySection[] {
  const sizes = [
    choice('', "Automatic (this screen's shape)"),
    ...(facts.sizes ?? []),
    ...sized(['960x540', '1280x720', '1600x900', '1920x1080'], '16:9'),
    ...sized(['640x480', '800x600', '1024x768', '1280x960'], '4:3')
  ]
  // A size typed into the environment table is offered too, so the picker can show it.
  const size = get(env, 'MACSHACK_SCREEN')
  if (size && !sizes.some((s) => s.data === size)) sizes.push(...sized([size], 'typed'))

  // Outside MacShack there are no facts: 60 Hz, as Steam's panel assumes without them.
  const hz = facts.hz || 60
  const rates = [choice('30', '30')]
  if (hz >= 120) rates.push(choice('40', '40'))
  rates.push(choice('', '60'))
  if (hz > 60) rates.push(choice('max', String(hz)))
  rates.push(choice('uncapped', 'Uncapped'))

  return [
    {
      id: 'display',
      title: 'MacShack Play: display',
      fields: [
        pick(
          'MACSHACK_SCREEN',
          'Resolution',
          "The screen size the game is given. Automatic matches this screen's shape; 16:9 and 4:3 show bars unless Scaling covers them.",
          sizes
        ),
        pick(
          'MACSHACK_SCALING',
          'Scaling',
          'Fit shows the whole picture, with bars if its shape differs. Fill crops the edges to cover the screen. Stretch covers it by distorting.',
          [choice('', 'Fit'), choice('fill', 'Fill'), choice('stretch', 'Stretch')]
        ),
        pick(
          'MACSHACK_FPS',
          'FPS limit',
          "Caps the game's frame rate. Lower rates save battery and heat; 40 and anything above 60 need a 120 Hz screen.",
          rates
        ),
        {
          kind: 'metalfx',
          label: 'MetalFX upscaling',
          description: 'The game draws smaller and the picture is scaled up, for speed. Direct3D 11 and 12 games.',
          choices: [choice('', 'Off'), choice('1.5', '1.5x'), choice('2.0', '2x')]
        },
        flip(
          'MADEIRA_FRAMEGEN',
          'Frame generation (experimental)',
          "Adds generated frames between the game's own. The FPS limit is ignored while it is on."
        ),
        flip('MTL_HUD_ENABLED', 'Metal HUD', "Apple's performance overlay: frame rate, frame time and memory.")
      ]
    },
    {
      id: 'compatibility',
      title: 'MacShack Play: compatibility',
      fields: [
        pick(
          'MACSHACK_SYNC',
          'Sync engine',
          "How the game's threads wait for each other. Fastsync is the fastest; try Madsync or Wine standard if a game hangs or stutters.",
          [choice('', 'Fastsync'), choice('madsync', 'Madsync'), choice('wine', 'Wine standard')]
        ),
        flip(
          'MADEIRA_FASTSYNC_SEM',
          'Fast semaphore waits (experimental)',
          'A quicker path for one kind of wait. Works with Fastsync only.'
        ),
        pick(
          'FEX_X87REDUCEDPRECISION',
          'x87 precision',
          'The floating-point maths of older and 32-bit games. Reduced is faster; Full is exact and can fix odd physics or animation.',
          [choice('', 'Automatic'), choice('1', 'Reduced (faster)'), choice('0', 'Full (accurate)')]
        ),
        flip(
          'MADEIRA_FEX_AVX',
          'AVX and AVX2',
          'Tells the game the processor has AVX and AVX2. Some games will not start without it; it can run slower.'
        ),
        pick(
          'MADEIRA_CPU_COUNT',
          'CPU cores reported',
          'How many processor cores the game sees. Fewer can help old games that misbehave with many.',
          [choice('', 'Automatic'), choice('1', '1'), choice('2', '2'), choice('4', '4'), choice('6', '6')]
        ),
        flip(
          'MACSHACK_NVIDIA',
          'Report an NVIDIA GPU',
          'The game sees an NVIDIA graphics card. Unlocks options some games hide, such as DLSS.'
        ),
        pick(
          'MADEIRA_REAL_SUSPEND',
          'Pause threads fully',
          "How the game's threads are stopped while memory is cleaned up. Automatic turns it on for Unity IL2CPP games; change it if a game freezes.",
          [choice('', 'Automatic'), choice('1', 'On'), choice('0', 'Off')]
        ),
        flip(
          'MACSHACK_BIGRESERVE',
          'Large memory reservations',
          'Lets the game set aside very large blocks of memory. For games that fail at start asking for more than is free.'
        )
      ]
    },
    {
      id: 'controls',
      title: 'MacShack Play: controls',
      fields: [
        flip(
          'MADEIRA_DINPUT_PAD',
          'Controller as DirectInput',
          'Also shows the controller to the game as a DirectInput pad. For older games that do not see an Xbox controller.'
        )
      ]
    }
  ]
}

// The field's current choice: '' is its default, and a flip is '1' (on) or ''. MetalFX is its factor, '2.0' when only
// its switch is set.
export function fieldValue(env: EnvVar[], field: PlayField): string {
  if (field.kind === 'metalfx') {
    if (get(env, metalfxSwitch) !== '1') return ''
    const config = get(env, metalfxConfig)
    return config.startsWith(factor) ? config.slice(factor.length) : '2.0'
  }
  if (field.kind === 'flip') return get(env, field.key) === '1' ? '1' : ''
  return get(env, field.key)
}

// The environment with the field set to `value`: the field's variables go, its new ones (none for '') go first, in
// the field's order, and every other variable stays in its place.
export function changeField(env: EnvVar[], field: PlayField, value: string): EnvVar[] {
  const pairs: EnvVar[] =
    field.kind === 'metalfx'
      ? [
          { key: metalfxSwitch, value: value ? '1' : '' },
          { key: metalfxConfig, value: value ? factor + value : '' }
        ]
      : [{ key: field.key, value: field.kind === 'flip' && value ? '1' : value }]
  const kept = env.filter((v) => !pairs.some((p) => p.key === v.key))
  return [...pairs.filter((p) => p.value), ...kept]
}
