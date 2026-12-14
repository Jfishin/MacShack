// SPDX-License-Identifier: GPL-3.0-or-later
// How the electron stand-in fails for what it does not do: an Electron API MacShack has not filled in throws when it is
// used, naming itself, instead of quietly doing nothing.

// A value that stands for `name`: reading a property gives the stand-in for name.property, and calling or
// constructing it throws. Symbols and `then` read as undefined, so it is not taken for a promise or an iterable.
export function standIn(name: string): any {
  const fail = () => {
    throw new Error(`${name} is not yet implemented in MacShack`)
  }
  return new Proxy(function () {}, {
    get: (_target, prop) =>
      typeof prop === 'symbol' || prop === 'then' ? undefined : standIn(`${name}.${prop}`),
    apply: fail,
    construct: fail
  })
}

// `members` as the stand-in for `name`: its own members (and its prototype's) work, and reading any other gives the
// failing stand-in above, so Heroic reaching for an API MacShack lacks is reported, not silently ignored.
export function partial<T extends object>(name: string, members: T): T {
  return new Proxy(members, {
    get: (target, prop, receiver) =>
      typeof prop === 'symbol' || prop === 'then' || prop in target
        ? Reflect.get(target, prop, receiver)
        : standIn(`${name}.${prop}`)
  })
}
