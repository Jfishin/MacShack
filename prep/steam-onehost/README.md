# Steam client tools (Mac)

MacShack runs Valve's macOS Steam client inside its own process (`host/ShackSteamClient.m`, `shims/SteamClient`). For
another Steam build, on a Mac:

- `gen_stubs.py` generates `shims/SteamClient`'s stubs (libShackSteamClient) from `ios-link-gaps.txt`, the client's iOS
  link gaps.
- `check_gaps.py <Steam.AppBundle/Steam> <MacShack.app/Frameworks>` checks a build for new gaps (want `hard 0` for the
  images Steam loads).
- `steamplay_sites.py <steamclient.dylib>` finds Steam Play's patch sites (needs capstone); they go into `kSites` in
  `host/ShackSteamPlay.m`.
