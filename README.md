<p align="center"><img src="Design/banner.png" alt="Chiaki voor Apple TV" width="100%"></p>

# Chiaki voor Apple TV

[![tvOS-build](https://github.com/Piggy90/chiaki-tvos/actions/workflows/tvos.yml/badge.svg)](https://github.com/Piggy90/chiaki-tvos/actions/workflows/tvos.yml)
[![Laatste release](https://img.shields.io/github/v/release/Piggy90/chiaki-tvos?label=release)](https://github.com/Piggy90/chiaki-tvos/releases/latest)
[![Licentie: AGPL-3.0](https://img.shields.io/badge/licentie-AGPL--3.0-blue)](LICENSE)

PS5 Remote Play op de Apple TV: speel je PlayStation 5 op een andere tv in huis, met een DualSense
of DualShock aan de Apple TV gekoppeld.

Gebouwd op **libchiaki** uit [chiaki-ng](https://github.com/streetpea/chiaki-ng) en een fork van
[inficity/chiaki-ios](https://github.com/inficity/chiaki-ios) (iPhone, iPad en Mac). Deze fork
voegt de **tvOS-versie** toe.

> **Status: experimenteel.** De app bouwt en installeert; streamen op een echte Apple TV wordt nog
> getest. Niet verbonden aan Sony Interactive Entertainment. PlayStation, PS5 en DualSense zijn
> merken van Sony Interactive Entertainment.

## Installeren

Er is geen App Store-versie. Je installeert de app zelf (sideloaden) met
[atvloadly](https://github.com/bitxeno/atvloadly) of Sideloadly; die zetten er met je Apple ID een
handtekening op.

1. Pak de nieuwste `ChiakiTV.ipa` van de [releases-pagina](https://github.com/Piggy90/chiaki-tvos/releases/latest).
2. In atvloadly: kies je Apple TV › installeren › plak de link in het veld **IPA URL**:
   ```
   https://github.com/Piggy90/chiaki-tvos/releases/latest/download/ChiakiTV.ipa
   ```
3. Met een gratis Apple ID is de app 7 dagen geldig; atvloadly vernieuwt hem automatisch.

Vereist: Apple TV 4K of HD met **tvOS 17** of nieuwer.

## Eerste keer koppelen

1. **PS5 toevoegen** met het IP-adres van de PS5 op je thuisnetwerk.
2. **Koppelen.** Daarvoor heb je nodig:
   - je **PSN-account-ID** (base64, bijvoorbeeld `AbCdEfGhIjk=`). Dezelfde waarde die chiaki-ng
     gebruikt. Weet je hem niet, dan haalt chiaki-ng hem voor je op via *Login to PSN*.
   - de **pincode** van de PS5: *Instellingen › Systeem › Remote Play › Apparaat koppelen*.
3. Daarna start je met één klik op de PS5 in de lijst. Staat de PS5 in rustmodus, dan maakt de app
   hem eerst wakker.

## Bediening

| Knop | Wat het doet |
|---|---|
| DualSense / DualShock | Alles gaat naar de PS5, ook Rondje en Options |
| Touchpad + OPTIONS | PS-knop |
| Siri Remote, terugknop | Streamen stoppen, met keuze om de PS5 in rustmodus te zetten |

Op tvOS gaan controllerknoppen normaal ook naar de menunavigatie van de Apple TV, waardoor Rondje
het streamscherm zou sluiten. Deze versie vangt de controller af zodat de knoppen alleen bij de PS5
aankomen.

## Wat de tvOS-versie anders doet

- Geen iCloud-sync van koppelingen: een gratis Apple ID mag die rechten niet gebruiken. Gegevens
  blijven op de Apple TV zelf.
- Geen import uit chiaki-ng (tvOS heeft geen bestandskiezer); koppelen gaat met de pincode.
- Geen aanraakbediening; een controller is nodig.
- Nederlandse interface.

## Zelf bouwen

De releases komen uit [GitHub Actions](.github/workflows/tvos.yml) op een macOS-runner. Elke push
naar `main` levert een `ChiakiTV.ipa` als artefact; een tag `v*` maakt een release. Je hebt dus
geen eigen Mac nodig.

Lokaal op een Mac met Xcode en [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
CHIAKI_PLATFORMS=appletvos ./scripts/bootstrap.sh   # submodule, OpenSSL, Opus, libchiaki, Xcode-project
xcodebuild -project ChiakiRemote.xcodeproj -target ChiakiRemoteTV -sdk appletvos \
  CODE_SIGNING_ALLOWED=NO build
```

Zonder `CHIAKI_PLATFORMS` bouwt hij ook voor iPhone, iPad en Mac, zoals het origineel.

| Pad | Inhoud |
|---|---|
| `tvOS/` | tvOS-specifieke code (`PlatformSupport.swift`) en het icoon |
| `Shared/` | SwiftUI-code die alle platforms delen |
| `ChiakiCore/` | CMake die libchiaki als statische bibliotheek bouwt |
| `scripts/` | bouwscripts; `make-tvos-icons.py` maakt het tvOS-icoon uit het iOS-icoon |

## Licentie en dank

[GNU AGPL-3.0](LICENSE) met [OpenSSL-uitzondering](LICENSE-OpenSSL-exception), dezelfde
voorwaarden als chiaki-ng. Verspreid je een build verder, dan hoort de broncode erbij.

| Onderdeel | Licentie |
|---|---|
| [chiaki-ng](https://github.com/streetpea/chiaki-ng) (libchiaki) | AGPL-3.0 + OpenSSL-uitzondering |
| [chiaki-ios](https://github.com/inficity/chiaki-ios), de iOS/Mac-app waar dit op voortbouwt | AGPL-3.0 |
| [OpenSSL](https://www.openssl.org) 3.5 | Apache-2.0 |
| [Opus](https://opus-codec.org) 1.5 | BSD-3-Clause |
| [nanopb](https://github.com/nanopb/nanopb), [Jerasure](https://github.com/tsuraan/Jerasure), [GF-Complete](https://github.com/ceph/gf-complete) | zlib / BSD-3-Clause |

De oorspronkelijke (Koreaanse) README van chiaki-ios staat in [`README.ko.md`](README.ko.md).
