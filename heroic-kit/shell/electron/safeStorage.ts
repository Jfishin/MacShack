// SPDX-License-Identifier: GPL-3.0-or-later
// electron.safeStorage as Electron does it on macOS: a random key kept in the Keychain, and AES encryption with it in
// the app. Encryption is synchronous in Electron and a Keychain read through the host is not, so the key is read once
// at start (attachHost, before app.whenReady resolves); Heroic seals only its SteamGridDB API key with it. Until the
// key is in, or if the host has no Keychain, isEncryptionAvailable() is false, and Heroic then keeps the key plainly.
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto'
import { call } from './host'
import { partial } from './standIn'

const KEYCHAIN_ITEM = 'safeStorage'
// Sealed data: a version byte, the 12-byte nonce, the ciphertext, then the 16-byte GCM tag.
const VERSION = 1

let key: Buffer | undefined

export async function loadSafeStorageKey() {
  try {
    let stored = await call<string | null>('keychain.get', { key: KEYCHAIN_ITEM })
    if (!stored) {
      stored = randomBytes(32).toString('base64')
      await call('keychain.set', { key: KEYCHAIN_ITEM, value: stored })
    }
    const bytes = Buffer.from(stored, 'base64')
    // A damaged item is left as it is: replacing it would lose what it sealed.
    if (bytes.length !== 32) throw new Error(`the Keychain item ${KEYCHAIN_ITEM} is not a 32-byte key`)
    key = bytes
  } catch (error) {
    console.error('MacShack safeStorage: encryption unavailable:', error instanceof Error ? error.message : error)
  }
}

function needKey(): Buffer {
  if (!key) throw new Error('Encryption is not available.')
  return key
}

export const safeStorage = partial('electron.safeStorage', {
  isEncryptionAvailable: () => key !== undefined,
  encryptString(plain: string): Buffer {
    const nonce = randomBytes(12)
    const cipher = createCipheriv('aes-256-gcm', needKey(), nonce)
    const sealed = Buffer.concat([cipher.update(plain, 'utf8'), cipher.final()])
    return Buffer.concat([Buffer.from([VERSION]), nonce, sealed, cipher.getAuthTag()])
  },
  decryptString(data: Buffer): string {
    if (data.length < 29 || data[0] !== VERSION) throw new Error('Error while decrypting the ciphertext provided.')
    const decipher = createDecipheriv('aes-256-gcm', needKey(), data.subarray(1, 13))
    decipher.setAuthTag(data.subarray(data.length - 16))
    return Buffer.concat([decipher.update(data.subarray(13, data.length - 16)), decipher.final()]).toString('utf8')
  }
})
