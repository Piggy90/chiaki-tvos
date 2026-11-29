<p align="center"><img src="Design/banner.png" alt="Chiaki for Apple TV" width="100%"></p>

# Chiaki for Apple TV

[![tvOS build](https://github.com/Piggy90/chiaki-tvos/actions/workflows/tvos.yml/badge.svg)](https://github.com/Piggy90/chiaki-tvos/actions/workflows/tvos.yml)
[![Latest release](https://img.shields.io/github/v/release/Piggy90/chiaki-tvos?label=release)](https://github.com/Piggy90/chiaki-tvos/releases/latest)
[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-blue)](LICENSE)

PS5 Remote Play on the Apple TV: play your PlayStation 5 on another TV in the house, with a
DualSense or DualShock paired to the Apple TV.

Built on **libchiaki** from [chiaki-ng](https://github.com/streetpea/chiaki-ng) and forked from
[inficity/chiaki-ios](https://github.com/inficity/chiaki-ios) (iPhone, iPad and Mac). This fork
adds the **tvOS app**.

> **Status: early, but working.** Pairing (QR sign-in + PIN) and streaming work on a real
> Apple TV; see the roadmap for what is next. Not affiliated with Sony Interactive Entertainment. PlayStation, PS5 and DualSense
> are trademarks of Sony Interactive Entertainment.

## Install

There is no App Store version. You sideload the app with
[atvloadly](https://github.com/bitxeno/atvloadly) or Sideloadly, which sign it with your Apple ID.

1. Get the latest `ChiakiTV.ipa` from the [releases page](https://github.com/Piggy90/chiaki-tvos/releases/latest).
2. In atvloadly: pick your Apple TV › install › paste this link into the **IPA URL** field:
   ```
   https://github.com/Piggy90/chiaki-tvos/releases/latest/download/ChiakiTV.ipa
   ```
3. With a free Apple ID the app is valid for 7 days; atvloadly refreshes it automatically.

Requires an Apple TV 4K or HD on **tvOS 17** or later.

## First-time pairing

On first launch a welcome screen walks you through it in three steps:

1. **Your PlayStation account.** Scan a QR code with your phone and approve in the PS App; the
   app gets your PSN account ID without typing. Or enter the ID yourself (base64, 12 characters,
   ends in `=`, the same value chiaki-ng uses).
2. **Add your PS5.** The app finds it on your home network (on or in rest mode); entering the IP
   address is the fallback.
3. **Pair** with the PIN shown on the PS5: *Settings › System › Remote Play › Pair Device*.

After that, one click on the PS5 in the list starts streaming. If the PS5 is in rest mode, the
app wakes it first. The welcome screen can be shown again from Settings.

## Controls

| Input | Action |
|---|---|
| DualSense / DualShock | Everything goes to the PS5, including Circle and Options |
| Touchpad + OPTIONS | PS button (e.g. to turn the PS5 off). The PS button itself opens the Apple TV's own menu: tvOS keeps it for the system |
| Siri Remote, Back button | Stop streaming, with the option to put the PS5 in rest mode |

On tvOS, controller buttons normally also drive the Apple TV's menu navigation, so Circle would
close the stream. This app captures the controller so its buttons only reach the PS5.

## How the tvOS app differs

- No iCloud sync of pairings: a free Apple ID can't use those entitlements. Data stays on the
  Apple TV.
- No import from chiaki-ng (tvOS has no file picker); pair with the PIN instead.
- No touch controls; a controller is required.
- The interface is currently in Dutch.

## Building

Releases are built by [GitHub Actions](.github/workflows/tvos.yml) on a macOS runner. Every push to
`main` produces a `ChiakiTV.ipa` artifact; a `v*` tag publishes a release. No Mac of your own needed.

Locally on a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
CHIAKI_PLATFORMS=appletvos ./scripts/bootstrap.sh   # submodule, OpenSSL, Opus, libchiaki, Xcode project
xcodebuild -project ChiakiRemote.xcodeproj -target ChiakiRemoteTV -sdk appletvos \
  CODE_SIGNING_ALLOWED=NO build
```

Without `CHIAKI_PLATFORMS` it also builds for iPhone, iPad and Mac, like the original.

| Path | Contents |
|---|---|
| `tvOS/` | tvOS-specific code (`PlatformSupport.swift`) and the app icon |
| `Shared/` | SwiftUI code shared by all platforms |
| `ChiakiCore/` | CMake that builds libchiaki as a static library |
| `scripts/` | build scripts; `make-tvos-icons.sh` builds the layered tvOS icon and Top Shelf from `Design/logo/` |

## License and credits

[GNU AGPL-3.0](LICENSE) with the [OpenSSL exception](LICENSE-OpenSSL-exception), the same terms as
chiaki-ng. If you distribute a build, the source code must come with it.

| Component | License |
|---|---|
| [chiaki-ng](https://github.com/streetpea/chiaki-ng) (libchiaki) | AGPL-3.0 + OpenSSL exception |
| [chiaki-ios](https://github.com/inficity/chiaki-ios), the iOS/Mac app this builds on | AGPL-3.0 |
| [OpenSSL](https://www.openssl.org) 3.5 | Apache-2.0 |
| [Opus](https://opus-codec.org) 1.5 | BSD-3-Clause |
| [nanopb](https://github.com/nanopb/nanopb), [Jerasure](https://github.com/tsuraan/Jerasure), [GF-Complete](https://github.com/ceph/gf-complete) | zlib / BSD-3-Clause |

The original (Korean) README of chiaki-ios is kept in [`README.ko.md`](README.ko.md).
