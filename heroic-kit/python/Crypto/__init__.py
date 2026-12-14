# SPDX-License-Identifier: GPL-3.0-or-later
# nile imports PyCrypto's name (Crypto), which is native; MacShack embeds pycryptodomex (Cryptodome), the same code under
# another name, so the modules nile uses are Cryptodome's own, registered under the old names.
import importlib
import sys

for _name in ("Cipher", "Cipher.AES", "Util", "Util.Padding", "PublicKey", "PublicKey.RSA", "Signature",
              "Signature.PKCS1_v1_5", "Hash", "Hash.SHA256"):
    sys.modules[f"{__name__}.{_name}"] = importlib.import_module(f"Cryptodome.{_name}")
