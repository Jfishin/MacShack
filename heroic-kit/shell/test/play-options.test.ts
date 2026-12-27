// SPDX-License-Identifier: GPL-3.0-or-later
// MacShack Play's settings in a Windows game's Heroic settings (play-options.ts) against Steam's Compatibility panel
// (host/steam-compat-panel.js): the same sections, fields, wording and choices, and the same variables written for
// every choice. Heroic keeps them as the game's environment variables; Steam keeps them as KEY=VALUE launch options.
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, test } from 'vitest'
import {
  changeField,
  fieldValue,
  playSections,
  type EnvVar,
  type PlayFacts,
  type PlayField
} from '../play-options'

// Steam's panel, called as host/probe/test_compat_panel.js calls it: a fake JSX runtime, Steam's three field
// components as names, and SteamClient catching what it writes.
const here = path.dirname(fileURLToPath(import.meta.url))
const panel = (0, eval)('(' + fs.readFileSync(path.join(here, '../../../host/steam-compat-panel.js'), 'utf8') + ')')
const jsx: any = { jsx: (type: string, props: any, key?: string) => ({ type, props, key }), Fragment: 'Fragment' }
jsx.jsxs = jsx.jsx
const c = { XY: 'section', Vb: 'dropdown', y4: 'toggle' }
let written = ''
;(globalThis as any).SteamClient = { Apps: { SetAppLaunchOptions: (_id: number, text: string) => (written = text) } }

const tokens = (env: EnvVar[]) => env.map((v) => v.key + '=' + v.value).join(' ')
const steam = (env: EnvVar[], facts: PlayFacts, d3dMetal = false) =>
  panel(
    {
      details: {
        unAppID: 7,
        vecPlatforms: ['windows'],
        strLaunchOptions: tokens(env),
        strCompatToolName: d3dMetal ? 'macshack_proton_d3dm' : 'macshack_proton'
      }
    },
    jsx,
    c,
    facts
  )
const steamFields = (tree: any): any[] => tree.props.children.flatMap((s: any) => s.props.children)
// What Steam writes when one of its fields is changed to `value` (a choice's data, or a toggle's '1' or '').
const steamChange = (env: EnvVar[], facts: PlayFacts, index: number, value: string, d3dMetal: boolean) => {
  const f = steamFields(steam(env, facts, d3dMetal))[index]
  f.props.onChange(f.type === 'toggle' ? value === '1' : { data: value })
  return written
}

const screen: PlayFacts = { sizes: [{ data: '904x680', label: '904 x 680 (this screen, lighter)' }], hz: 120 }
const field = (label: string, env: EnvVar[] = [], facts: PlayFacts = screen): PlayField => {
  const f = playSections(env, facts)
    .flatMap((s) => s.fields)
    .find((x) => x.label === label)
  expect(f, label).toBeDefined()
  return f!
}
const choices = (f: PlayField) => (f.kind === 'flip' ? [] : f.choices)

test.each([false, true])("has the same settings as Steam's Compatibility panel (D3DMetal: %s)", (d3dMetal) => {
  const typed: EnvVar[] = [{ key: 'MACSHACK_SCREEN', value: '1000x700' }]
  for (const facts of [screen, { hz: 60 }]) {
    for (const env of [[], typed]) {
      const tree = steam(env, facts, d3dMetal)
      const sections = playSections(env, facts, d3dMetal)
      expect(sections.map((s) => s.title)).toEqual(tree.props.children.map((s: any) => s.props.label))
      expect(sections.map((s) => s.id)).toEqual(tree.props.children.map((s: any) => s.key))
      const ours = sections.flatMap((s) => s.fields)
      const theirs = steamFields(tree)
      expect(ours.length).toBe(theirs.length)
      ours.forEach((f, i) => {
        const t = theirs[i]
        expect(f.label).toBe(t.props.label)
        expect(f.description).toBe(t.props.description)
        expect(f.kind).toBe(t.type === 'toggle' ? 'flip' : t.key === 'metalfx' ? 'metalfx' : 'pick')
        if (f.kind !== 'metalfx') expect(f.key).toBe(t.key)
        expect(choices(f)).toEqual(t.type === 'toggle' ? [] : t.props.rgOptions.map((o: any) => ({ data: o.data, label: o.label })))
      })
    }
  }
})

test.each([false, true])('writes and reads the same variables as Steam for every choice (D3DMetal: %s)', (d3dMetal) => {
  // A variable the player typed stays, as a launch option the player typed stays in Steam.
  const start: EnvVar[] = [{ key: 'WINEDEBUG', value: '-all' }]
  steamFields(steam(start, screen, d3dMetal)).forEach((t, i) => {
    const f = playSections(start, screen, d3dMetal).flatMap((s) => s.fields)[i]
    const values = f.kind === 'flip' ? ['1', ''] : f.choices.map((x) => x.data)
    for (const value of values) {
      const env = changeField(start, f, value)
      // The MetalFX case holds both of its variables: DXMT_METALFX_SPATIAL_SWAPCHAIN and DXMT_CONFIG's factor.
      expect(tokens(env), `${f.label} = ${value}`).toBe(steamChange(start, screen, i, value, d3dMetal))
      const shown = steamFields(steam(env, screen, d3dMetal))[i]
      expect(fieldValue(env, f)).toBe(shown.type === 'toggle' ? (shown.props.checked ? '1' : '') : shown.props.selectedOption)
    }
  })
})

test('shows defaults when no variable is set', () => {
  expect(fieldValue([], field('Resolution'))).toBe('')
  expect(fieldValue([], field('Metal HUD'))).toBe('')
  expect(choices(field('FPS limit')).map((x) => x.label)).toEqual(['30', '40', '60', '120', 'Uncapped'])
  expect(choices(field('FPS limit', [], {})).map((x) => x.label)).toEqual(['30', '60', 'Uncapped'])
})

test('a choice adds its variable in front and keeps the variables the player typed', () => {
  const typed: EnvVar[] = [{ key: 'WINEDEBUG', value: '-all' }]
  const sized = changeField(typed, field('Resolution'), '1280x720')
  expect(sized).toEqual([
    { key: 'MACSHACK_SCREEN', value: '1280x720' },
    { key: 'WINEDEBUG', value: '-all' }
  ])
  expect(changeField(sized, field('Resolution'), '800x600')).toEqual([
    { key: 'MACSHACK_SCREEN', value: '800x600' },
    { key: 'WINEDEBUG', value: '-all' }
  ])
  expect(changeField(sized, field('Resolution'), '')).toEqual(typed)
  const hud = changeField([], field('Metal HUD'), '1')
  expect(hud).toEqual([{ key: 'MTL_HUD_ENABLED', value: '1' }])
  expect(changeField(hud, field('Metal HUD'), '')).toEqual([])
  expect(changeField([], field('Sync engine'), 'madsync')).toEqual([{ key: 'MACSHACK_SYNC', value: 'madsync' }])
})

test('shows a typed size', () => {
  const env: EnvVar[] = [{ key: 'MACSHACK_SCREEN', value: '1000x700' }]
  const f = field('Resolution', env)
  expect(fieldValue(env, f)).toBe('1000x700')
  expect(choices(f)).toContainEqual({ data: '1000x700', label: '1000 x 700 (typed)' })
})

test('MetalFX sets and clears its two variables together', () => {
  const f = field('MetalFX upscaling')
  const env = changeField([{ key: 'X', value: '1' }], f, '1.5')
  expect(env).toEqual([
    { key: 'DXMT_METALFX_SPATIAL_SWAPCHAIN', value: '1' },
    { key: 'DXMT_CONFIG', value: 'd3d11.metalSpatialUpscaleFactor=1.5' },
    { key: 'X', value: '1' }
  ])
  expect(fieldValue(env, f)).toBe('1.5')
  expect(changeField(env, f, '')).toEqual([{ key: 'X', value: '1' }])
  expect(fieldValue([{ key: 'DXMT_METALFX_SPATIAL_SWAPCHAIN', value: '1' }], f)).toBe('2.0')
})
