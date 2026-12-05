# Mesh Chat

Offline, end-to-end encrypted chat over a **Bluetooth LE mesh**. If the person
you're writing to is out of Bluetooth range, the message hops through other
phones running the app until it reaches them.

- Text, **stickers**, **photos (PNG/JPG)**, **voice messages**, **videos** and **any file**
- No internet, no server, no accounts
- Multi-hop relaying with TTL, de-duplication, store-carry-forward and learned routes for large files
- X25519 + HKDF-SHA256 + AES-256-GCM: only the two people in a conversation can read anything, including every file chunk
- Contacts are discovered automatically (trust on first use) and can be **verified** by scanning a QR code
- **Offline AI assistant** (optional, off by default): a Gemma model runs on the phone, answers from a bundled first-aid / emergency knowledge base, summarizes chats and suggests replies. Phones without a model can **ask a nearby phone over the mesh**. Nothing is ever uploaded (section 11)
- Clean Architecture (domain / data / presentation) + `flutter_bloc` + `get_it`
- Modern UI: Plus Jakarta Sans font, gradient bubbles, doodle wallpaper, light and dark themes

---

## 1. Big picture

```
┌────────────────────────── presentation (Flutter + Cubits) ──────────────────────────┐
│ Onboarding · Home (chat list, nearby strip, mesh card) · Chat (bubbles, composer,   │
│ sticker panel, voice recorder) · Image/Video viewers · Profile/QR · QR scanner      │
└───────────────▲─────────────────────────────────────────────────────────────────────┘
                │ calls use cases
┌───────────────┴──────────────── domain (pure Dart) ─────────────────────────────────┐
│ Entities: ChatMessage, Attachment, StickerRef, Contact, Sticker, MeshStatus …       │
│ Use cases: SendTextMessage, SendSticker, SendAttachment, WatchConversation …        │
│ Interfaces: ChatRepository, StickerRepository, MediaPicker, VoiceRecorder …         │
└───────────────▲─────────────────────────────────────────────────────────────────────┘
                │ implemented by
┌───────────────┴──────────────── data ───────────────────────────────────────────────┐
│ Repositories · SQLite data sources · ChatMeshDataSource (encrypt/pack)              │
│ FileTransferManager (chunks, resume, selective repeat) · MediaProcessor (compress)  │
│ device/ (image_picker, file_picker, record)                                         │
└───────────────▲─────────────────────────────────────────────────────────────────────┘
                │ uses
┌───────────────┴──────────────── core ───────────────────────────────────────────────┐
│ crypto · database · storage/MediaStore · ui (theme, shared widgets)                  │
│ mesh/MeshNode ── routing/MeshRouter ── protocol/(packet, content, fragmenter)        │
│              └── transport/MeshTransport ◄── ble/BleMeshTransport                    │
└─────────────────────────────────────────────────────────────────────────────────────┘
```

**The dependency rule:** arrows only point inward. The domain layer imports
nothing from Flutter, SQLite, BLE or plugins. Even the microphone and pickers
are interfaces in `domain/services/` with implementations in `data/device/`.
[`lib/app/di/injection_container.dart`](lib/app/di/injection_container.dart)
is the only file that knows every concrete class.

## 2. Folder map

| Path | What it is |
|---|---|
| `lib/app/` | App shell: `app.dart` (providers, themes, routing), `home_page.dart` (composes features), `di/` |
| `lib/core/constants/mesh_constants.dart` | **Every tunable value**: UUIDs, TTL, chunk size, limits, timings |
| `lib/core/crypto/` | Key generation, ECDH, HKDF, AES-GCM |
| `lib/core/mesh/protocol/` | Packet format, `message_content.dart` (text/sticker/manifest), payloads, fragmentation |
| `lib/core/mesh/routing/` | `MeshRouter` (flooding, relay buffer, learned routes), `SeenCache` |
| `lib/core/mesh/transport/` | `MeshTransport` interface + BLE implementation |
| `lib/core/power/` | `PowerProfile` + `MeshPowerController`: foreground/background radio profiles |
| `lib/core/lifecycle/app_visibility.dart` | Is the app visible, which chat is on screen (read receipts, notifications, power) |
| `lib/core/notifications/` | System notifications (`flutter_local_notifications`) |
| `lib/core/background/` | Android foreground service + short wake locks (method channel) |
| `lib/app/notifications/` | `MessageNotifier`: new message → notification |
| `lib/core/storage/media_store.dart` | Where files live; random-access chunk read/write; SHA-256 |
| `lib/core/ui/` | Theme (`AppTheme`, `AppPalette`), shared widgets (gradient avatar/buttons, formatters) |
| `lib/features/identity/` | Your key pair, onboarding, profile + QR |
| `lib/features/contacts/` | Contacts from announces / QR scans, key pinning, QR scanner |
| `lib/features/chat/` | Messages, attachments, file transfer, media processing, chat UI |
| `lib/features/stickers/` | Sticker packs (bundled + "My stickers"), picker panel |
| `lib/features/mesh/` | Start/stop mesh, permissions, status card |
| `lib/features/ai/` | Offline AI: model import, assistant, knowledge base (RAG), chat summaries and smart replies, distributed inference (section 11) |
| `lib/core/constants/ai_constants.dart` | Every AI tunable: timeouts, thresholds, limits, benchmark prompts |
| `lib/app/ai_bridge.dart` | Plugs AI widgets into the chat screen; the chat feature never imports the AI feature |
| `assets/knowledge/` | Knowledge-base Markdown files with front matter. Add a `.md` file to extend it |
| `docs/ai/` | `PLAN.md` (design decisions) and `DISTRIBUTED_INFERENCE.md` (protocol, sequence diagrams) |
| `docs/TWO_PHONE_TEST.md` | Checklist for real phones: direct, robustness, relay, AI, recording speeds |
| `assets/stickers/` | 125 open-source stickers + `packs.json` (generated by `tool/fetch_assets.py`) |
| `test/` | Unit tests, including a **virtual radio** that simulates multi-hop and lossy links |

## 3. How a text or sticker travels

1. `ChatCubit` → use case → `ChatRepositoryImpl` looks up the contact's public key.
2. `ChatMeshDataSource` builds the packet: the header is generated first, then the content is sealed with AES-256-GCM using the header as associated data.
3. The message is saved as **queued** together with its encrypted bytes, then handed to `MeshNode`.
4. `MeshRouter` picks the targets: the recipient directly if it's a neighbour, otherwise every neighbour except the one the packet came from.
5. Relays de-duplicate by packet ID, decrement the TTL, forward the packet and keep a copy to hand to new neighbours later (store-carry-forward).
6. The recipient decrypts, pins the sender's key, stores the message and replies with an encrypted ACK, which turns the message **✓✓ delivered**.
7. When the recipient actually *looks at* the chat (app in the foreground, chat on screen), it sends an encrypted **READ receipt**, which turns the message **✓✓ read** (coloured ticks).

| Ticks | Status | Meaning |
|---|---|---|
| ⏱ | queued | Nobody in range yet; retried automatically |
| ✓ | sent | Handed to at least one neighbour |
| ✓✓ | delivered | The recipient's phone confirmed it (encrypted ACK; for files: complete and SHA-256 verified) |
| ✓✓ coloured | read | The recipient opened the chat (encrypted read receipt) |
| ⚠ | failed | No ACK within 24 h (a late receipt still upgrades it) |

How receipts behave:

- A status **only moves forward**: a late ACK never turns "read" back into "delivered".
- "Read" implies "delivered", so a receipt also finishes a message whose ACK was lost.
- **One receipt covers many messages** (up to 200 ids in one packet). Messages that arrive in a burst while the chat is open are batched for 1.2 s.
- Receipts are **reliable**: they sit in their own outbox (`read_receipts` table) and are retried with backoff until the sender ACKs them. A retransmitted receipt passes the duplicate filter so it can be ACKed again, like a message.
- Messages are **not** marked read while the app is in the background, behind the notification shade, or while another chat is on top.
- Attachments get their read receipt only once the whole file has arrived. The sender treats "read" as "delivered" and stops uploading.

**Stickers travel as an ID** (`packId/stickerId/emoji`, about 20 bytes). Every
install ships the same packs, so a sticker costs as little airtime as a short text.

## 4. How a photo / voice / video / file travels

```
sender                                                       receiver
  │  MediaProcessor: compress, thumbnail, SHA-256                │
  │── MESSAGE(manifest: size, chunks, sha256, thumb) ──────────►│ bubble appears instantly
  │── CHUNK 0 ─► CHUNK 1 ─► … CHUNK n (each encrypted) ────────►│ written at offset i·2048
  │                                                             │ stalled 6 s? →
  │◄──────────── CHUNK_REQUEST(missing ranges, encrypted) ──────│ (backoff 6 s → 60 s)
  │── only the missing chunks (fresh packet ids) ──────────────►│
  │                                                             │ all chunks + SHA-256 ok
  │◄──────────────────────── ACK(manifest) ─────────────────────│
  ✓✓ delivered
```

- **Manifest**: a normal encrypted message (retried by the outbox until ACKed) carrying the transfer ID, size, chunk count, SHA-256, mime type, file name, duration, size in pixels, a ~1–2 KB blurred **thumbnail** and the voice **waveform**.
- **Chunks**: 2 KB each, sealed separately. The transfer ID and index are bound into the AES-GCM associated data. Relays cannot read them.
- **Selective repeat**: the receiver keeps a bitmap and asks only for what's missing. Only the intended recipient may request chunks.
- **Resumable**: progress and bitmaps live in SQLite, so transfers continue after an app restart or when people come back into range.
- **Learned routes**: every received packet teaches a relay "node X is behind link L". Chunks follow the freshest route instead of flooding, and fall back to flooding when no route is known.
- **Fair sharing**: chunks from different transfers are sent round-robin, and text messages slip in between them.

| What | Processing | Typical size |
|---|---|---|
| Photo | JPEG, max 1280 px, quality 72, EXIF/GPS removed | 80–200 KB |
| PNG/JPG sent as "File" | untouched, shown inline | original |
| Voice | AAC-LC mono 16 kHz 24 kbit/s, max 3 min | ≈ 3 KB/s |
| Video | 640×480, max 30 s; low preset if still > 5 MB | 3–4 MB |
| Any file | untouched | max 5 MB |

**Be realistic about speed.** BLE moves roughly 10–20 KB/s per hop, so a
photo takes seconds and a video can take minutes over several hops. Between
Android phones, Nearby Connections (Bluetooth Classic / Wi-Fi) is used when
available and is much faster. The bubble appears the moment a file is picked,
and every attachment shows live progress.

**Measured, not guessed:** each phone logs every finished transfer (bytes,
time, hops, resend requests). Tap the mesh card on the home screen for the
**Transfer speed** page: median KB/s per path and a CSV export. The procedure
for real phones is in [`docs/TWO_PHONE_TEST.md`](docs/TWO_PHONE_TEST.md).

## 5. Stickers

| Pack | Source | License |
|---|---|---|
| Blobs | [Blobmoji](https://github.com/C1710/blobmoji) | Apache 2.0 |
| Mood, Cute animals, Vibes | [Microsoft Fluent Emoji 3D](https://github.com/microsoft/fluentui-emoji) | MIT |
| My stickers | images the user imports | the user's own |

- `python3 tool/fetch_assets.py` re-downloads everything and regenerates `packs.json`. Edit the lists at the top of the script to change the packs. It also inlines the CSS in the Blobmoji SVGs, because `flutter_svg` ignores `<style>` blocks and those shapes would otherwise render black.
- The licenses are registered in `main.dart` and shown under Profile → Open-source licenses.
- **Custom stickers**: "My stickers" → **+** turns any image into a 320 px PNG sticker. Custom stickers are sent as small attachments, so the friend sees them without having the pack.
- Characters such as Peach & Goma are copyrighted and are **not** bundled. Users can import images they have the rights to as their own stickers.

## 6. Wire protocol

**Link layer**: `0x01 HELLO version(1) nodeId(8)` · `0x02 DATA fragment`

**Fragment**: `groupId(2) index(1) count(1) chunk`. A packet is at most 255 fragments, so mesh packets are kept under 3800 bytes (valid even at the minimum 20-byte MTU).

**Mesh packet** (44-byte header):
`version(1) type(1) ttl(1) hops(1) packetId(16) sender(8) recipient(8) timestamp(8) payload`

| type | payload |
|---|---|
| 1 ANNOUNCE | `publicKey(32) nameLen(1) name` |
| 2 MESSAGE | `senderPublicKey(32) nonce(12) enc(content) mac(16)` |
| 3 ACK | `nonce(12) enc(messageId) mac(16)` |
| 4 CHUNK | `transferId(16) index(2) nonce(12) enc(data) mac(16)` |
| 5 CHUNK_REQUEST | `nonce(12) enc(transferId, ranges) mac(16)` |
| 6 READ | `nonce(12) enc(count(1), messageId(16)·count) mac(16)`, ACKed like a message |
| 7 AI_CAPS | public: `capVer flags publicKey(32) modelId maxContext battery queue kbHash(8) adSeq [ttlSeconds]`. Flooded, TTL 3, never buffered |
| 8 AI | `senderPublicKey(32) nonce(12) enc(aiVer kind requestId(16) attempt body) mac(16)`. Routed, never buffered |

Types 7 and 8 are specified in [`docs/ai/DISTRIBUTED_INFERENCE.md`](docs/ai/DISTRIBUTED_INFERENCE.md). Older app versions drop unknown types.

**Content** (inside MESSAGE): `1 TEXT utf8` · `2 STICKER pack id emoji` · `3 ATTACHMENT manifest`

## 7. Security model

- **Identity**: an X25519 key pair kept in the Keychain / Android Keystore. **Node ID** = `SHA-256(publicKey)[0..8]`.
- **Pairwise key**: `HKDF-SHA256(X25519(myPriv, theirPub), salt = sorted ids)`.
- **AES-256-GCM** for every message, receipt, chunk and chunk request, with the header bound as AAD.
- **Verification**: scanning a QR code marks a contact *Verified*. Otherwise the first key seen is pinned, and a later key change is rejected.
- **Files** are verified end to end with SHA-256 before they are shown as received.
- **Limitations**: no forward secrecy (next step: the Double Ratchet); relays can see metadata (sender and recipient IDs, timing, transfer sizes).

## 8. BLE design notes

- Every phone is both a central (`flutter_blue_plus`) and a peripheral (`ble_peripheral`). A HELLO handshake identifies peers, and duplicate links are resolved deterministically.
- Data goes central → peripheral as writes *without* response when the characteristic allows it (the stack's flow control, recovery by selective repeat), and peripheral → central as indications.
- Indications are flow-controlled in the vendored plugin: `updateCharacteristic` completes only when Android reports `onNotificationSent` (one in flight per device) or iOS's `updateValue` accepts the value (else it retries from `peripheralManagerIsReady`). No fixed sleeps.
- On Android, `MultiTransport` runs Nearby Connections next to BLE: one link per neighbour, frames over the fastest radio, BLE as fallback. Nearby discovery stops in the background.
- No advertised name: on Android, the plugin would rename the phone's adapter and overflow the 31-byte advertisement.

## 9. Running it

```bash
flutter pub get
flutter test     # 244 tests: crypto, protocol, multi-hop, file transfer over a lossy radio, radios (MultiTransport),
                 # transfer stats, AI (codecs, RAG, failover, privacy, accuracy scoring), UI at 4 sizes × 2 text scales
flutter run      # on REAL phones — BLE doesn't work in emulators/simulators
```

CI (`.github/workflows/ci.yml`) runs `dart format` (check), `flutter analyze`, `flutter test` and an Android debug build on every push to `main` and on pull requests.

To see multi-hop: use 3 phones, with A and C too far apart to connect directly and B in the middle.

**Before shipping:**
- Change `applicationId` (Android) and the bundle id (iOS) from `com.example.*`, and the service UUIDs in `mesh_constants.dart`.
- `flutter_blue_plus` 2.x: the code passes `License.nonprofit` (free for personal, educational and non-profit use). **Commercial apps need its paid license**, or another BLE library behind `MeshTransport`.
- **Background:** see section 10.
- Version pins: `permission_handler ^12.0.1` (13 needs compileSdk 37, which AGP 9.0.1 can't resolve yet). The iOS deployment target is 15.0 because `file_picker` needs 14 or later.

## 10. Background, notifications and battery

### Running in the background

| | How it stays alive | Limits |
|---|---|---|
| Android | `MeshRelayService` (foreground service, type `connectedDevice`) is started with the mesh. The Flutter engine belongs to the process (`MeshEngine.kt`), not the activity, so Back or swiping the app away does **not** stop the mesh | A persistent "Mesh Chat is active" notification is required. Some OEM "battery savers" (Xiaomi, Huawei, …) still kill apps; users may need to whitelist it |
| iOS | `bluetooth-central` / `bluetooth-peripheral` background modes | iOS duty-cycles background BLE. A backgrounded iPhone's advertisement is only visible to other iPhones, so an Android phone cannot *discover* it, but existing connections keep working. Force-quitting the app stops it |

### Message notifications

`MessageNotifier` (app layer) listens to new incoming messages and shows **one notification per conversation** (Android MessagingStyle with the unread lines; iOS grouped by thread). No notification appears for the chat on screen. Opening a chat removes its notification, and tapping a notification opens that chat, even when the tap restarts the activity.

### Battery

The radio is the main cost. `MeshPowerController` switches between two profiles depending on whether the app is visible (`lib/core/power/`):

| | Foreground | Background |
|---|---|---|
| BLE scan (Android) | low latency | **low power** (hardware duty cycle ≈ 10 %), each device reported once and de-duplicated natively |
| Scanning while all connection slots are used | stopped | stopped |
| Idle connections (Android central) | balanced interval | **low-power interval** |
| Connections moving a file | high priority (auto, > 6 KB / 2 s) | high priority |
| Periodic announce | 45 s | 3 min |
| Flooded announce when a neighbour joins | at most every 15 s, otherwise TTL 1 | at most every 60 s |
| CPU | awake (screen on) | **sleeps**; a 20 s wake lock only while packets flow |

Always on:

- Advertising uses `ADVERTISE_MODE_BALANCED` (≈ 250 ms) instead of low latency (patched in `packages/ble_peripheral`).
- No permanent wake lock. The old foreground service held one 24/7.
- The file-transfer timer only runs while a transfer is active, and the outbox timer returns immediately with nobody in range or nothing pending.
- Receipt bookkeeping does not trigger UI re-queries.

### Can messages hop through phones that don't have the app?

**No.** A phone only relays mesh packets if it runs this app (or something that speaks the same protocol). A phone without it has no code to receive, store and forward our data, and neither iOS nor Android lets an app use other phones' Bluetooth as a relay. (Apple Find My and Google's Find My Device networks do relay through strangers' phones, but they are closed and only carry location beacons.)

What helps instead:

- **Store-carry-forward** (already built in): a phone with the app that walks from one group to another carries the messages along.
- **Dedicated relay nodes**: a cheap always-on board (e.g. an ESP32 with BLE, powered by USB) running a small firmware that speaks this protocol can fill gaps where nobody with the app is standing. Relays never decrypt anything, so a node only needs the routing layer: link layer + fragmenter + `MeshRouter`.

## 11. Offline AI

An optional assistant that works with **no internet and no server**. It is off by default: open
**My profile → AI assistant**. With AI off, the app behaves exactly as without the feature: no model
is loaded and no AI packets are sent or answered. Phones in the middle still relay other people's
encrypted AI packets.

### What it does

| Feature | Where it runs | Needs |
|---|---|---|
| **Assistant**: questions, streamed answers, Stop, history on this phone | this phone, or a nearby phone (opt-in) | a language model, or a nearby provider |
| **Knowledge base**: answers cite `First aid basics › Burns`; tap a source to read it | this phone (retrieval); the provider resolves chunk ids | EmbeddingGemma for search |
| **Emergency banner**: shows the Turkmenistan numbers (03/003 ambulance, 01/001 fire, 02/002 police, 04/004 gas) above the answer | keyword detector in RU/EN/TR/TK, independent of the model | nothing |
| **"What did I miss?"** in a chat: map-reduce summary of unread messages | **this phone only** | a local model |
| **Smart replies**: 3 short suggestions above the composer | **this phone only**, lowest priority | a local model |
| **Share my AI**: answer questions from nearby phones | this phone | a local model |

### Privacy

1. **Nothing is uploaded.** The release APK has **no `INTERNET` permission**. The manifest removes
   it even if a plugin merges it in. `tool/check_release_permissions.sh` checks a built release APK and
   fails if the permission shows up. The OS itself prevents any upload.
2. **Chat history never leaves the phone for AI.** Summaries and smart replies are never delegated
   to another phone, and the mesh request format has no field for history.
3. **A nearby provider gets only the typed question**, end-to-end encrypted, after the user
   confirms "processed on *name* (2 hops, verified contact)". Providers never store or log it.
4. Tests check these rules: `test/features/ai/privacy_invariants_test.dart` scans the source and the
   manifest, and the assistant tests inspect the bytes sent.

### Battery

On-device inference is the most power-hungry thing the app does, so the AI side is built to stay
idle unless someone is actually waiting for an answer:

| What | Rule |
|---|---|
| Model in memory | Loaded on first use; unloaded after 3 min idle (30 s once the app is in the background) unless the phone shares its AI |
| Smart replies | Never load the model on their own: only when it is already loaded or the phone is charging, never below 20 % battery, cancelled when the app leaves the screen |
| Sharing | Pauses itself below 20 % battery when not charging |
| Capability ads | Every 30 s on screen, every 2 min with the screen off; each ad says how long it stays valid |
| Wake lock | Only while generating for a nearby phone with the screen off, renewed per chunk |
| Radio | Tokens are batched into chunks (≤ 1 packet / 200 ms); AI packets follow learned routes instead of flooding and are never stored for later |
| UI thread | Model loading and generation run off the UI isolate (LiteRT-LM); import hashing runs in a background isolate |

### Getting a model (no in-app download)

Because the app cannot reach the internet, the user downloads the model file in a browser and
imports it. The AI settings screen shows each model's size and download page with a copy button.

| Model | File size | For |
|---|---|---|
| Gemma 3 1B (default) | 584 MB | most phones |
| Gemma 3 270M | 304 MB | phones with < 4.5 GB RAM |
| Gemma 4 E2B | 2.6 GB | strong phones |
| Gemma 3n E2B | 3.7 GB | strong phones |
| EmbeddingGemma 2 | 165 MB | knowledge-base search |

Gemma 3 models are gated: sign in to Hugging Face in the browser and accept the license first.
**Import model file** copies the file into app storage, then checks its size and SHA-256 against
the catalog. A wrong or damaged file is rejected. Local models need Android 11+ on 64-bit ARM and
≥ 3 GB RAM. Older phones keep every chat feature and can use AI from a nearby phone.

### Architecture

```mermaid
flowchart LR
    subgraph presentation
      AP[AssistantPage] --> AC[AssistantCubit]
      CP[ChatPage slots] --> BR[AiBridge<br/>app layer]
    end
    subgraph domain
      AR[(AssistantRepository)]
      KR[(KnowledgeRepository)]
      IE[(InferenceEngine)]
    end
    subgraph data
      ARI[AssistantRepositoryImpl] --> SCH[InferenceScheduler<br/>local &gt; mesh &gt; smart replies]
      SCH --> EAI[EdgeAiInferenceEngine<br/>flutter_edge_ai / LiteRT-LM]
      ARI --> KRI[KnowledgeRepositoryImpl<br/>chunker + SQLite vectors]
      ARI --> RIC[RemoteInferenceClient<br/>failover, reorder, resume]
      PS[ProviderService<br/>queue, rate limit, replay log] --> SCH
      RIC --> AMD[AiMeshDataSource<br/>encrypt / pack]
      PS --> AMD
    end
    AC --> AR
    BR --> CAS[ChatAssistService<br/>summaries, smart replies] --> SCH
    AR -.-> ARI
    AMD --> MN[MeshNode / MeshRouter<br/>packet types 7, 8]
```

`flutter_edge_ai` is imported only in `data/engine/`. Everything above it depends on interfaces, so
tests run the whole stack with a fake model.

### Distributed inference

A phone without a model (B) asks a nearby phone that shares one (A), possibly through relays:

1. Providers broadcast an `AI_CAPS` ad every 30 s (2 min with the screen off) with model, battery,
   charging, queue length, knowledge-base hash and how long the ad stays valid.
2. B picks the best provider: few hops, short queue, battery ≥ 20 % or charging. B sends the
   question in encrypted `AI` packets along the route learned from the ad. If both phones bundle
   the same knowledge base, B sends **chunk ids instead of text** (~70 B instead of ~7 KB), which
   matters with a 3.8 KB packet limit.
3. A streams the answer in batches (≤ every 200 ms). B reorders by sequence number and asks for
   gaps again.
4. If A goes silent or refuses, B **fails over** to the next provider with the same request id and
   the text received so far, and the new provider *continues* the answer.

Full specification, timeouts and sequence diagrams:
[`docs/ai/DISTRIBUTED_INFERENCE.md`](docs/ai/DISTRIBUTED_INFERENCE.md).

### Benchmark

**My profile → AI assistant → Metrics & benchmark** runs 5 fixed prompts (`AiConstants.benchmarkPrompts`)
on this phone or on a chosen nearby phone. It records TTFT, total latency, tokens/s, hops,
failovers and battery, then exports **CSV** and a **Markdown table**.

Results (fill in from real phones; the app produces this table):

| Path | Hops | Runs (ok) | Median TTFT | Median total | Tokens/s | Failovers |
|---|---|---|---|---|---|---|
| On this phone | – | TBD | TBD | TBD | TBD | TBD |
| Via mesh | 1 | TBD | TBD | TBD | TBD | TBD |
| Via mesh | 2 | TBD | TBD | TBD | TBD | TBD |
| Via mesh | 3 | TBD | TBD | TBD | TBD | TBD |

Model: TBD · Phones: TBD · Battery: TBD % per 10 answers.

**How to measure:**

1. Build in **profile** mode (`flutter run --profile`) on 4 phones. Import the same model on the
   provider and turn on **Share my AI**. On the requester, turn on **Use AI from nearby devices**.
2. Put the phones on one desk. On each phone, open *Debug: mesh topology* and untick neighbours so
   they form a line A–B–C–D. This tool is hidden in release builds.
3. On A, run the benchmark locally. Then run it against the provider at 1, 2 and 3 hops, 3 times
   each.
4. Unplug the chargers for the battery figure. Export the Markdown table and paste it above.

### Accuracy test

The benchmark measures speed; **Performance → Accuracy test** measures correctness. It asks a
fixed set (`lib/features/ai/data/metrics/eval_set.dart`) on this phone and scores the answers
automatically:

- **Knowledge** (38 questions, en/ru/tr): answerable from the bundled guide, asked with retrieval
  on, scored by the facts the answer must contain (e.g. "20 minutes" for cooling a burn).
- **Exam-style multiple choice** (math, science, geography, language, logic, history; en/ru),
  asked *without* the guide, to answer "can a small on-device model pass a school test?". The
  chosen letter is parsed from "B", "(B)", "Answer: B", Cyrillic "В" or the option's text.

It outputs a Markdown table per category and language, and every answer as CSV for review.
Results (fill in from real phones):

| Model | All | Knowledge | Exam questions | Avg time |
|---|---|---|---|---|
| Gemma 3 270M | TBD | TBD | TBD | TBD |
| Gemma 3 1B | TBD | TBD | TBD | TBD |
| Gemma 3n E2B | TBD | TBD | TBD | TBD |

Expect small models to do well on the guide (the answer is in the prompt) and poorly on
reasoning and arithmetic; do not rely on them for exams.

**Calibrating the retrieval threshold:** with EmbeddingGemma imported, type questions into
*Retrieval test* on the same screen. It shows the top 8 chunks with similarities and no
threshold. Choose a value between the lowest score of a relevant chunk and the highest score of an
irrelevant one, then set `AiConstants.similarityThreshold` (default 0.35). Check questions in each
language you support.

### Limitations and future work

- **Model quality:** a 1B model can be wrong. Answers carry the knowledge-base source, and the
  emergency banner does not depend on the model. The model is told never to give medication doses,
  and answers that look like doses get a warning.
- **Latency over BLE:** every hop adds delay to the first token. Beyond 3 hops providers are not
  used.
- **Old app versions** don't relay AI packets.
- **Providers see the question** (they have to run the model on it); relays see metadata only.
- **Not yet:** group chats (so "What did I miss?" is 1:1 only), translated knowledge-base files
  (`*.ru.md`, …) for better non-English retrieval, iOS model memory tuning on real devices, and
  splitting one long answer across several providers.

GIFs: *TBD: assistant answering offline · failover between two providers · "What did I miss?"*
