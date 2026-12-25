# Building and installing MacShack

[Back to the README](../README.md)

MacShack is source only for now: you build it on a Mac and install it with your own Apple developer account.

## What you need

**On your Mac**

- Xcode 26.4 or newer (Mac App Store), signed in to your Apple Account (Xcode > Settings > Accounts), and its Metal
  compiler, which is a download of its own: `xcodebuild -downloadComponent MetalToolchain`.
- [Homebrew](https://brew.sh), then XcodeGen, CMake and Ninja: `brew install xcodegen cmake ninja` (CMake and Ninja
  build the OpenGL driver, metalgldrv; without them the apps build without it).
- An Apple developer account. A free one works, with limits: apps stop opening after 7 days until you install them
  again, at most 3 apps can be installed through it at once, and it can register 10 new App IDs a week. MacShack uses
  two App IDs (the app and its JIT extension); MacShack Play, where games run, is a third, and a second installed app.

**On your iPhone or iPad**

- iOS 26 or later (tested on iOS 27, iPhone 17 Pro Max and iPad Pro M5).
- Developer Mode on: Settings > Privacy & Security > Developer Mode. It appears after the device has been connected to
  Xcode once.
- On iPad, Full Screen Apps (Settings > Multitasking & Gestures) for mouse look: on Windowed Apps, iPadOS does not lock
  the pointer, so the cursor stays and the camera stops at the screen's edge (the app switcher and back is a stopgap).
- [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN), turned on. Games that need JIT (Unity Mono, Intel and Windows
  games) start only while it is on. It is no longer in the App Store: if you had it before, download it again from your
  purchases; if not, build it from its source, which takes a paid developer account.
- Free space: Steam is a 410 MB download and its setup needs 3 GB free. Windows games are another 620 MB download; they
  need 3 GB free while they are set up and take about 2 GB after that. Plus your games.

**For MacShack's first run** (it asks for these, sent over with AirDrop):

- Your development certificate as a `.p12` file with a password: Keychain Access > My Certificates > the Apple
  Development certificate > Export. Xcode creates that certificate the first time it signs an app for your account,
  so this comes after your first build.
- Your device's pairing file in the RPPairing (Remote Pairing) format, made on your Mac with
  [idevice_pair](https://github.com/jkcoxson/idevice_pair) and saved as `pairingFile.plist`. An older pairing file
  stops JIT with "missing public_key".
- Your Steam account.

A Bluetooth controller is nice to have; MacShack also has an on-screen pad.

## Build and install

```sh
git clone --recurse-submodules https://github.com/Jfishin/MacShack.git && cd MacShack
git -C vendor/AArchX apply ../../prep/aarchx/macshack.patch
curl -LO https://github.com/Jfishin/MacShack/releases/download/prebuilt-deps/macshack-prebuilt-deps.tar.gz
tar -xzf macshack-prebuilt-deps.tar.gz
prep/python/fetch_python.sh
prep/python/fetch_pycryptodomex.sh
```

The `prebuilt-deps` download holds Unity's Mono rebuilt for MacShack's JIT and AArchX's data for Intel games, which
take special tools to build. Both can be rebuilt from `prep/unity-mono` and `prep/aarchx`; sources and licenses are in
`build/prebuilt-deps-NOTICE.txt`. `fetch_python.sh` downloads python.org's Python for iOS, which MacShack embeds, and
`fetch_pycryptodomex.sh` builds pycryptodomex for it (legendary's AES, for Epic downloads) into `vendor/python-packages`.

Create `Signing.local.xcconfig` in the same folder (git ignores it) with your team ID and a bundle ID of your own:

```
DEVELOPMENT_TEAM = ABCDE12345
MACSHACK_BUNDLE_ID = com.yourname.macshack
```

Your team ID is in Xcode > Settings > Accounts, or at developer.apple.com under Membership. Then generate the project,
build and install (`xcrun devicectl list devices` shows your device's ID):

```sh
xcodegen generate
xcodebuild -project MacShack.xcodeproj -scheme MacShack -configuration Release \
  -destination 'generic/platform=iOS' -allowProvisioningUpdates -derivedDataPath build build
xcrun devicectl device install app --device <device-id> build/Build/Products/Release-iphoneos/MacShack.app
```

Then build and install **MacShack Play** the same way, with `-scheme MacShackPlay` and
`build/Build/Products/Release-iphoneos/MacShackPlay.app`: every game runs in it. You can also open
`MacShack.xcodeproj` in Xcode and run either scheme on your device. With a free account, the device asks you to trust it
before the first start: Settings > General > VPN & Device Management.

## Updating

```sh
git pull
git submodule update --init --force && git submodule foreach 'git clean -fd'
```

The second line takes MacShack's patches out of the projects in `vendor/`, so go on with "Build and install" from its
second line, `xcodegen generate` included. Install both apps over the old ones: games, saves and settings stay. Then open
**Settings > Windows Games** in MacShack, which has an **Update** button when this version brings a newer engine. Heroic
asks to be set up again when it needs a newer kit; its games and sign-ins stay.
