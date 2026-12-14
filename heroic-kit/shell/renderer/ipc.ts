// SPDX-License-Identifier: GPL-3.0-or-later
// The bridge's window.__macshackIpc (bridge/heroic-bridge.js), which the host injects before the preload runs.
export interface MacShackIpc {
  send(channel: string, ...args: unknown[]): void
  invoke(channel: string, ...args: unknown[]): Promise<unknown>
  on(channel: string, listener: (...args: any[]) => void): () => void
  post(message: object): void
  onHost(t: string, listener: (message: any) => void): () => void
}

export function bridge(): MacShackIpc {
  const ipc = (window as unknown as { __macshackIpc?: MacShackIpc }).__macshackIpc
  if (!ipc) throw new Error("MacShack's IPC bridge is not in this page")
  return ipc
}
