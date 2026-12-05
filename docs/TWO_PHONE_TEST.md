# Two- and three-phone test

Unit tests run the mesh on a simulated radio. This checklist covers what only real phones can
show: Bluetooth timing, the Nearby (Wi-Fi) links, background behaviour, and real speeds. Run it
before a release and after any change under `lib/core/mesh/` or `packages/ble_peripheral/`.

## Setup

| Phone | Role | Notes |
|---|---|---|
| A | sender | Android 12+ |
| B | receiver | Android, or an iPhone for the cross-platform row |
| C | relay (part 3 only) | any |

1. Install the same build on every phone (`fvm flutter run --release`, or the APK).
2. Turn on Bluetooth. Accept "Nearby devices" (and, on Android 13+, nearby Wi-Fi devices).
3. Add each other as friends with the QR codes, and verify the safety number on one pair.
4. On each phone, open the mesh card → **Transfer speed** → **Clear**, so the results only
   contain this run.

Optional: keep logs open with `adb logcat | grep -E "\[transfer\]|\[mesh\]|NearbyMesh"`. Every
finished transfer prints a line like
`[transfer] received image 180000 B in 9200 ms = 19.1 KB/s, hops 0, requests 0, extra chunks 0`.

## Part 1 — direct link (A ↔ B, about 2 m apart)

| # | Do | Expect |
|---|---|---|
| 1.1 | A sends a text | ✓ then ✓✓ within ~2 s |
| 1.2 | B sends a text back | same |
| 1.3 | A sends a camera photo | Bubble with the photo **immediately**, ring spinning; ✓✓ when done. B's bubble shows a blurred preview first, then the photo |
| 1.4 | Take the photo in 1.3 with location tagging on; copy the received file from B (`adb pull` from the app's `media/` folder) and open it in an EXIF viewer | No GPS position, no camera metadata |
| 1.5 | A records a 20 s voice note | Plays on B, with waveform |
| 1.6 | A sends a 25 s video | Bubble appears at once with "Compressing video…"; arrives on B under 5 MB and plays |
| 1.7 | A picks a 50 s video | Trimmed to 30 s, still sent (no "too large" error) |
| 1.8 | B sends a 2–4 MB PDF | Arrives; SHA-256 check passes (✓✓ on B's side) |
| 1.9 | Repeat 1.3 with B as sender | Both directions are similar in speed (the old 40 ms pacing made the peripheral direction slower) |

## Part 2 — robustness

| # | Do | Expect |
|---|---|---|
| 2.1 | Start a 3 MB transfer, walk B out of range for 30 s, come back | Transfer resumes and completes (selective repeat), no restart from 0 |
| 2.2 | Start a transfer, force-close the app on B, reopen | Resumes from the saved progress |
| 2.3 | Lock A's screen during a transfer | Continues (foreground relay service) |
| 2.4 | Turn Bluetooth off on A | Mesh card shows "Bluetooth is off"; messages queue (🕒) and go out after it is back on |
| 2.5 | Android ↔ Android only: turn Wi-Fi off on both | Links stay up over Bluetooth; transfers slow down but complete |

## Part 3 — relay (A — C — B)

Place A and B out of range of each other (different floors or ~40 m apart outdoors) with C in
the middle; check the home screen: A and B each show only C nearby.

| # | Do | Expect |
|---|---|---|
| 3.1 | A sends a text to B | ✓✓ arrives through C; C cannot read it |
| 3.2 | A sends a photo to B | Arrives; B's Transfer speed shows "Received, 1 relay" |
| 3.3 | Move C away mid-transfer, then back | Transfer pauses, then completes |

## Part 4 — offline AI (one phone with a model)

| # | Do | Expect |
|---|---|---|
| 4.1 | AI → Performance → **Accuracy test** | Runs all questions; copy the table into the README |
| 4.2 | Phone without a model: Assistant → ask a first-aid question with "Ask nearby phones" on | Answer streams from the phone that shares its model |
| 4.3 | Provider phone below 20 % battery, not charging | It stops offering its model |

## Recording the results

On each phone: Transfer speed → **Copy CSV**, and paste into a spreadsheet. Note the phone
models, OS versions, distance, indoor/outdoor and whether Nearby was available. The median per
path ("direct", "1 relay", "sent") is the number to report.

| Date | Phones | Path | Kind | Size | Median KB/s | Notes |
|---|---|---|---|---|---|---|
| | | direct | photo | | | |
| | | direct | video | | | |
| | | 1 relay | photo | | | |
