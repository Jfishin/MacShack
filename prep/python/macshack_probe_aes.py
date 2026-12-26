"""prep/python/test_pycryptodomex_ios.sh's AES-GCM check: legendary decrypts Epic's chunks with pycryptodomex's AES-GCM,
whose native pieces MacShack builds for iOS (prep/python/fetch_pycryptodomex.sh). Exit 0 when the vector decrypts and
verifies, else 1. The vector is pycryptodomex 3.23.0's lib/Cryptodome/SelfTest/Cipher/test_GCM.py:548-557."""

KEY = "feffe9928665731c6d6a8f9467308308"
NONCE = "cafebabefacedbaddecaf888"
PLAINTEXT = ("d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72"
             "1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b391aafd255")
CIPHERTEXT = ("42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e"
              "21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091473f5985")
TAG = "4d5c2af327cd64a62cf35abd2ba6fab4"


def main():
    from Cryptodome.Cipher import AES
    h = bytes.fromhex
    plain = AES.new(h(KEY), AES.MODE_GCM, nonce=h(NONCE)).decrypt_and_verify(h(CIPHERTEXT), h(TAG))
    raise SystemExit(0 if plain == h(PLAINTEXT) else 1)
