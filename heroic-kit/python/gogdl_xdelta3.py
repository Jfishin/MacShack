# SPDX-License-Identifier: GPL-3.0-or-later
"""A stub for gogdl's C extension gogdl_xdelta3, which gogdl imports at load and uses only to apply delta patches.

Until the extension is built for iOS, an update that needs a patch fails here, with a message the tool reports,
and a full download or repair (no patches) works.
"""


def patch(source, patch, target, queue):
    raise NotImplementedError("delta patches are not available in MacShack yet: repair the game instead")
