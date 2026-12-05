# Offline AI — Implementation Plan

Status: **implemented (phases 1–5)** · Branch: `feature/offline-ai` · Flutter 3.47.9 (FVM) · `flutter analyze` clean, 118 tests pass
(baseline before this work: 36 tests on Flutter 3.44.4).
Still open, needs real phones: benchmark numbers, GIFs, threshold calibration with EmbeddingGemma, checking plugin
registration on an API < 30 device, and `flutter build ios --no-codesign` (README §11).
Verified 2026-12-01: `flutter build apk --release` succeeds and `tool/check_release_permissions.sh` reports no `INTERNET` permission.

This plan adapts the spec to what is actually in this repository. Section 1 lists what I found,
section 2 lists **where the spec and the codebase disagree** (decisions needed before coding),
sections 3–8 describe the design per phase, section 9 the commit sequence.

---

## 0. Privacy invariants (non-negotiable, enforced by tests)

**There is no AI server.** Inference runs on this phone, or (Phase 4, opt-in) on a nearby phone the user
explicitly confirms, over the encrypted mesh. Nothing goes to Google, Hugging Face, or any cloud.

1. **Chat history never leaves the device for AI purposes** — not to the internet, not to a mesh provider.
   "What did I miss?" and smart replies are **local-only**: without a local model these features are hidden;
   they are never delegated to a nearby phone.
2. **The mesh request cannot carry chat data by construction.** `RemoteInferenceClient` accepts only an
   `AssistantQuestion` = the text the user typed in the Assistant screen + knowledge-base chunk references.
   No assistant history, no chat messages, no contact names. The AI feature's `data/mesh/` code must not import
   anything from `features/chat/`.
3. **Providers keep nothing.** Remote questions/answers are never written to disk or logs on the provider;
   metrics store only sizes and timings. No `debugPrint` of prompts or answers anywhere (local or remote).
4. **Internet is used only to download model files** (HTTP GET from the configured URL, on an explicit tap).
   Static scan of `flutter_edge_ai` 2.8.0 / `_litertlm` 1.22.1 / `_rag` 1.3.0 / `_sqlite` 2.3.0 (Dart/Kotlin/Swift
   sources): only GET requests (size probe, manifest, download) to huggingface.co; no analytics, telemetry or
   upload code. Native LiteRT binaries were not inspected.
   Note: the **release build has no `INTERNET` permission today** (only the debug manifest has it), so the OS
   itself currently guarantees nothing can be uploaded. See §2 Q7.

**Enforcement:** unit tests assert that catch-up and smart replies make zero calls to the mesh client; a
source-scan test fails if `lib/features/ai/data/mesh/**` imports `features/chat`; codec tests assert the
`REQUEST` wire format has no field for history; a test asserts provider-side jobs are not persisted.

---

## 1. What the codebase gives us

| Area | What exists | Consequence for AI work |
|---|---|---|
| Transport | `BleMeshTransport` everywhere; on Android, `MultiTransport([NativeP2pTransport(), BleMeshTransport()])` adds Nearby Connections links between Android phones (wired 2026-12-04; iOS Multipeer side not written). | AI traffic must still live with BLE throughput (~10–20 KB/s per hop) on any path that touches an iPhone. Token streaming is tiny, so this is fine; we design for BLE. |
| Link / packet | 44-byte header, `PacketType` enum (codes 1–6), **max 3800 bytes per mesh packet** (255 fragments × minimum MTU). | One AI packet ≤ ~3.6 KB of payload. A request with 4 RAG chunks (~6–8 KB, more in Cyrillic) does **not** fit → multi-part requests / RAG by reference (§6.4). |
| Backward compatibility | `MeshPacket.decode` returns `null` for an unknown `type` code → old versions **drop and do not relay** new packet types. | Old app versions ignore AI packets (spec ✓), but an AI request cannot hop *through* an old-version phone. Documented as a limitation. |
| Routing | `MeshRouter`: flooding for chat packets, learned reverse-path routes for bulk (`isBulk`), relay buffer (store-carry-forward, 30 min) for every non-announce packet. | AI response chunks must **not** be flooded nor buffered (stale tokens replayed 20 min later are useless). New router flags: `isRouted` and `isEphemeral` (§6.3). |
| Discovery / heartbeat | `ANNOUNCE` (public key + name), every 45 s foreground / 3 min background, TTL 4. `packet.hops` gives hop distance. | Capability ads reuse the same timer and hop counting, as a separate small broadcast type (§6.2). |
| Crypto | X25519 → HKDF → AES-256-GCM pairwise keys, header as AAD (`CryptoService.encryptFor/decryptFrom`). | AI payloads reuse it unchanged: requests are readable only by the chosen provider, relays see only metadata. |
| State management | `flutter_bloc` **Cubits**, `get_it` (`sl`), Clean Architecture (domain/data/presentation per feature), `Result<T>` + `Failure`, use cases. | New `lib/features/ai/` follows the same layout. No new state-management library. |
| Storage | `sqflite` via `AppDatabase` (schema v3, manual migrations, `changes` notifier). No key-value settings store yet. | AI tables go in a v4 migration; settings via `shared_preferences` (already a transitive dependency of the AI package). |
| Chats | **1:1 only** (`contactId`). There are no group chats. | Spec's "What did I miss? in a group chat" needs a decision (§2, Q3). |
| Settings screen | None. Only "My profile" (QR + licenses). | New "AI" settings page, reachable from the home app bar. |
| Tests | `test/helpers/fake_network.dart`: `FakeRadio` / `FakeTransport` simulate multi-hop and lossy links with real `MeshNode`s. | The Phase 5 multi-node failover test can run real `MeshNode` + `MeshRouter` + crypto in memory; only the LLM is faked. |
| Device info | `device_info_plus` 13.3 already exposes `physicalRamSize`, `freeDiskSize` (Android). | RAM / storage checks without new packages. Battery needs `battery_plus`, mobile-data warning needs `connectivity_plus`. |
| Android | `minSdk = flutter.minSdkVersion` = **24**. | Conflicts with the AI engine (§2, Q2). |
| Knowledge files | 4 docs + README added to `assets/knowledge/` (all `language: en`). | Ingestor skips `README.md` and files without front matter. Questions in RU/TR/TK rely on EmbeddingGemma's cross-lingual retrieval; translated files (`*.ru.md`, …) will improve recall — the threshold is calibrated per language in the eval set. |

## 2. Contradictions with the spec — decisions

**Decided (2026-12-01):**

| # | Decision |
|---|---|
| 1 | Use `flutter_edge_ai` (successor of `flutter_gemma`). |
| 2 | **A** — upgrade Flutter to 3.47.x (own commit) and use `flutter_edge_ai_sqlite`, behind a `VectorStore` interface. |
| 3 | **A** — keep minSdk 24; `tools:overrideLibrary` + runtime gate (API ≥ 30, arm64) for local AI; older phones can use mesh AI. |
| 4 | "What did I miss?" for **1:1 chats**. |
| 5 | ~~HF token field~~ → superseded by #7: no token in the app. The user signs in to Hugging Face **in the browser** to download gated models. |
| 6 | Relay AI packets by default (`relayAiTraffic` constant). |
| 7 | **No `INTERNET` permission in release builds.** Models are imported from a file the user downloaded in a browser. See §0 and §4. |

Details of each option:

1. **`flutter_gemma` is discontinued.** pub.dev: 1.11.4 (2026-10-05) is marked *discontinued, replaced by
   `flutter_edge_ai`*; fluttergemma.dev redirects to flutteredge.ai. Same author, same modular design, models carry
   over. **Plan: use `flutter_edge_ai` 2.8.0** (core) + `flutter_edge_ai_litertlm` 1.22.1 (engine + LiteRT
   embeddings) + `flutter_edge_ai_rag` 1.3.0. Old API names in the spec (`createChat`, `generateEmbedding`,
   `addDocument`, `searchSimilar`) no longer exist; I'll code against `getActiveModel / openChat /
   generateChatResponseAsync`, `getActiveEmbedder / embed`, `RagIndex.add / search`.
2. **SQLite vector store needs Flutter ≥ 3.47.** `flutter_edge_ai_sqlite` 2.3.0 declares `flutter: >=3.47.0`;
   this project is on 3.44.4 (3.47.9 is available). Options:
   - **A. Upgrade Flutter to 3.47.x** in its own commit, re-run all tests + an Android build, then use the package
     (what the spec asks for).
   - **B. Own vector store** in the existing `sqflite` DB: brute-force cosine over a few hundred 768-d vectors
     (~1.5 MB, < 10 ms). No Flutter upgrade, no second SQLite library.
   Either way it sits behind a `VectorStore` interface so tests use an in-memory implementation.
3. **minSdk.** LiteRT-LM (`.litertlm`) and LiteRT embeddings require **Android minSdk 30, arm64-v8a only**.
   The app is minSdk 24. Options:
   - **A. Keep minSdk 24** with `tools:overrideLibrary` for the AI plugins and a runtime gate
     (`SDK_INT >= 30 && arm64`): older phones keep chatting exactly as today and can still use **mesh AI**
     (Phase 4) as requesters. Must be verified on a real API < 30 device that plugin registration doesn't crash.
   - **B. Raise minSdk to 30** for the whole app: simplest, but Android 7–10 phones lose the app entirely
     (violates "don't break existing features").
   - C. MediaPipe `.task` engine (works below 30) — maintenance-only upstream, and embeddings still need 30.
4. **Group chats don't exist.** Options: implement "What did I miss?" for **1:1 chats** (summarize unread /
   since-last-read messages), or build group chats first (a large separate project: group keys, membership,
   fan-out). I recommend 1:1 now; the summarizer is chat-type agnostic, so groups can reuse it later.
5. **Gemma 3 1B and 270M are gated on Hugging Face** (license acceptance + token). Gemma 4 E2B (2.3 GB) and
   EmbeddingGemma 2 are public. Options: a "Hugging Face token" field in AI settings (stored in secure storage);
   a build-time `--dart-define=HUGGINGFACE_TOKEN`; or mirror the `.litertlm` files under your own URL (check Gemma
   terms). The catalog URL is configurable in all cases.
6. **Relaying AI packets with AI off.** For multi-hop to work, a phone in the middle must relay AI packets even if
   *its* AI is off. Relaying is protocol-level, encrypted, and small; I plan to relay by default and add a
   `relayAiTraffic` constant. "AI off ⇒ behaves as before" then holds for everything the user can see.

## 3. Architecture

```
lib/core/constants/ai_constants.dart        every AI tunable (timeouts, batch interval, k, thresholds, limits)
lib/core/mesh/protocol/ai_payloads.dart      wire codecs for AI_CAPS and the encrypted AI envelope (pure Dart)
lib/core/mesh/routing/mesh_router.dart       + isRouted / isEphemeral handling for the new types

lib/features/ai/
  domain/
    entities/      AiModelSpec, AiSettings, AssistantMessage, SourceRef, KnowledgeDoc/Chunk,
                   ProviderCapability, InferenceJob, InferenceStats, MetricEvent
    services/      InferenceEngine, Embedder, VectorStore, DeviceProbe (RAM/disk/battery/network)
                   ← interfaces only; fakes in tests
    repositories/  ModelRepository, AssistantRepository, KnowledgeRepository, MeshInferenceRepository,
                   AiSettingsRepository, MetricsRepository
    usecases/      AskAssistant, SummarizeUnread, SuggestReplies, ReindexKnowledge, …
    prompts/ai_prompts.dart   ← THE one file with system prompt + summary + smart-reply prompts
    safety/emergency_detector.dart
  data/
    engine/        EdgeAiInferenceEngine, EdgeAiEmbedder (the only files importing flutter_edge_ai)
    scheduler/     InferenceScheduler — single worker, priority queue (local user > mesh > smart replies)
    knowledge/     FrontMatter, MarkdownChunker, KnowledgeIngestor, VectorStore impl
    mesh/          AiMeshDataSource (encrypt/pack), CapabilityTable, ProviderSelector,
                   ProviderService (server side), RemoteInferenceClient (client side), ReorderBuffer
    metrics/       MetricsRecorder (SQLite) + CSV export
  presentation/
    cubit/         AiSettingsCubit, ModelManagerCubit, AssistantCubit, KnowledgeCubit,
                   CatchUpCubit, SmartRepliesCubit, AiDebugCubit
    pages/         AiSettingsPage, AssistantPage, KnowledgePage, ChunkViewerPage, AiDebugPage
    widgets/       SourceChips, SmartReplyBar, CatchUpSheet, EmergencyBanner
```

- **Feature flag:** `AiSettings.enabled` (default **off**). When off, AI cubits are never created, no model is
  loaded, no AI packets are sent or answered, and the chat screen renders exactly as today.
- **Chat stays AI-agnostic:** `ChatPage` gets two optional slots (`appBarActions`, `composerAccessory`) that
  `HomePage` (app layer) fills with AI widgets. The chat feature never imports the AI feature — consistent with
  "features never import each other's pages".
- **One generation at a time.** The engine serializes generation anyway, so every AI use (assistant, catch-up,
  smart replies, mesh requests) goes through `InferenceScheduler`. This is also where provider fairness lives.
- `flutter_edge_ai` types never leak past `data/engine/`; everything above depends on the interfaces.

## 4. Phase 1 — Local assistant

**Dependencies:** `flutter_edge_ai`, `flutter_edge_ai_litertlm`, `shared_preferences`, `connectivity_plus`,
`battery_plus`, `yaml` (front matter, Phase 3). (`connectivity_plus` dropped: no in-app download.)
Android: **no `INTERNET` permission** — add `<uses-permission android:name="android.permission.INTERNET"
tools:node="remove"/>` to the main manifest, because plugins (e.g. `background_downloader`, pulled in by
`flutter_edge_ai`) can merge it in. A build check (`tool/check_permissions.sh`, run on the release APK with
`aapt dump permissions`) fails if `INTERNET` shows up. minSdk per §2 Q3. iOS: increased-memory-limit entitlements; keep
`platform :ios, '15.0'`; verify `flutter build ios --no-codesign`.

**Model manager** (`AiModelSpec` catalog in `ai_constants.dart`, all `.litertlm`):

| id | Size | Role | Gated |
|---|---|---|---|
| `gemma3-1b` (default) | ~584 MB | default, multilingual | yes |
| `gemma3-270m` | ~304 MB | weak phones (< 4 GB RAM) | yes |
| `gemma4-e2b` | ~2.4 GB | strong phones (≥ 8 GB) | no |
| `gemma3n-e2b` | ~3.0 GB | strong phones | yes |
| `embeddinggemma2-270m` | ~165 MB + 71 MB cache | Phase 3 embeddings | no |

- **Get the model:** the settings screen shows each model's size, its download page/URL (copy button) and short
  instructions ("open in your browser, sign in to Hugging Face, accept the Gemma license, download").
- **Import:** "Import model file" → `file_picker` → copy into the app's private `models/` folder with progress and
  cancel → verify file size and SHA-256 against the catalog entry (wrong or corrupted file → clear error + retry)
  → `installModel(...).fromFile(path)`. States `notInstalled → importing(p) → verifying → installed |
  failed(retry)`; delete via `uninstallModel` + remove the file.
- Before import: free disk ≥ size × 1.3, otherwise block. (The mobile-data warning is not needed: the app
  downloads nothing.)
- The same flow imports the EmbeddingGemma file for Phase 3.
- Device probe: RAM < 3 GB or API < 30 → "Use AI from nearby devices" (Phase 4); RAM < 4 GB → suggest 270M.

**Assistant screen:** separate entry in the home app bar (only when AI is on). Streaming tokens, stop, clear history,
loading/error states. History persisted in an `ai_messages` table (v4 migration); context trimmed to the model
window using a conservative chars→tokens estimate (the package has no token counter).

**System prompt** in `ai_prompts.dart` (language mirroring; concise; "I don't know"; cite titles; emergency
numbers 03/003, 01/001, 02/002, 04/004 + "alert people via the mesh chat" first; no medication doses).
**Safety layer outside the model:** a 1B model follows instructions unreliably, so a deterministic
`EmergencyDetector` (keyword lists in RU/EN/TR/TK) shows an `EmergencyBanner` with the numbers *above* the answer
whenever a question looks like an emergency, regardless of what the model writes. The prompt still asks the model
to do the same.

## 5. Phase 2 — AI inside chats (local only)

- **"What did I miss?"** (1:1, see §2 Q4): app-bar action when the chat has ≥ N unread incoming text messages.
  Map-reduce: pack messages into chunks under a token budget → summarize each → summarize the summaries.
  Result in a bottom sheet; never sent anywhere.
- **Smart replies:** when the chat is open and the last message is incoming text, generate 3 short replies at
  the lowest scheduler priority (cancelled when the user types or a higher-priority job arrives). Toggle in
  settings. Parsed from one-per-line output, deduplicated, length-capped.
- Nothing in Phases 1–3 touches the mesh (unit test asserts no packets sent).

## 6. Phase 3 — Knowledge base (RAG)

- `assets/knowledge/` registered as a directory in `pubspec.yaml`; files are discovered at runtime via
  `AssetManifest`, so adding a `.md` is enough.
- Front matter (`title, language, category, last_reviewed, sources`) parsed with `package:yaml`.
- `MarkdownChunker` (pure Dart): split on headings, keep the heading path (`Burns › First aid`), pack sections
  into ~300–500 tokens with ~50-token overlap; never split inside a list item if avoidable. If the embedder
  still rejects a chunk (`EmbeddingInputTooLongException`, 1024-token limit), split it further.
- **Stable chunk IDs:** `sha256(path | headingPath | text)[0..16]`. **KB hash:** over all files + chunker
  version + embedder id. Re-ingest when the hash changes (stored in a settings key).
- Query: embed with `retrievalQuery` task type → top-k = 4 → drop below the similarity threshold (start at
  0.35, calibrated with a small eval set and kept in `ai_constants.dart`) → prompt with titles → answer with
  `Sources: <title> › <section>` chips; tap opens `ChunkViewerPage`. Nothing relevant → answer normally with
  "not from the knowledge base".
- Knowledge screen: documents (title, language, category, last reviewed, chunk count) + "Re-index".
- Vector store per §2 Q2.

## 7. Phase 4 — Distributed inference over the mesh

Full spec goes into `docs/ai/DISTRIBUTED_INFERENCE.md`; key design points:

### 7.1 New packet types (protocol version stays 1)

| code | type | addressing | crypto | router |
|---|---|---|---|---|
| 7 | `AI_CAPS` | broadcast, TTL 3 | public (like ANNOUNCE) | flooded, **not buffered** |
| 8 | `AI` | unicast | AES-GCM pairwise, header as AAD | **learned route**, flood fallback, **not buffered** |

`AI_CAPS`: `capVer | flags(charging, accepting) | publicKey(32) | modelId | maxContext | battery% | queueLen |
queueMax | kbHash(8) | adSeq`. Including the public key lets requesters encrypt immediately (verified against
the node id like ANNOUNCE). Sent on the announce timer and on significant change (rate-limited). Entries expire
after 3× the interval. Hop count comes from the packet header.

`AI` envelope (inside the ciphertext, so relays can't even tell request from response):
`aiVer | kind | requestId(16) | attempt | body`. Kinds: `REQUEST`, `REQUEST_PART`, `ACCEPTED{queuePos}`,
`CHUNK{seq, textDelta}`, `END{lastSeq, stats}`, `ERROR{code, message}`, `CANCEL`, `RESUME{fromSeq}`.
Unknown kinds / higher `aiVer` are ignored → forward-compatible.

### 7.2 Request contents and the 3.8 KB limit

`REQUEST {requestId, originId, prompt, rag, maxTokens, hopLimit, createdAt, continuation?}`.
`rag` is one of: `none` · `refs{kbHash, chunkIds}` (requester retrieved locally; provider resolves IDs from its
own copy of the same bundled KB — ~70 bytes instead of ~7 KB) · `providerRetrieves` · `inline{text}` (when KB
hashes differ). Requests larger than one packet are split into up to 4 `REQUEST_PART`s, reassembled by `requestId`.

### 7.3 Routing, hop limit, loops

Requests follow the route learned from the provider's `AI_CAPS`; responses follow the reverse path learned from
the request. `hopLimit` → providers farther away are not selected, and it bounds the packet TTL. Providers never
forward a request to another provider (no chaining), so request loops are impossible by construction; the
packet-level seen-cache already stops flooding loops.

### 7.4 Selection, reliability, fairness

- **Score** (pure function, unit-tested): exclude stale ads, full queues, `battery < 20% && !charging`;
  `score = hops·Wh + queueLen·Wq + (charging ? 0 : (100−battery)·Wb)`; ties → fewer hops → node id.
- **Timeouts:** first-token (default 25 s, extended by `ACCEPTED{queuePos}`), inactivity (15 s), overall (120 s).
- **Ordering:** `ReorderBuffer` by `seq`; gap not filled within 3 s → `RESUME{fromSeq}`.
- **Idempotency:** provider keys jobs by `(originId, requestId)`. Duplicate REQUEST while running → re-send
  `ACCEPTED`; after completion → replay from a bounded per-request response log (10 min). A request is never
  executed twice by the same provider.
- **Failover:** on timeout or `ERROR(busy|shuttingDown)`, mark provider failed, best-effort `CANCEL` to it, pick
  the next one, send the same `requestId` with `attempt+1` and `continuation` = text received so far, so the new
  provider continues the answer (falls back to a restart if continuation doesn't fit). UI: "Switched to <name>".
- **Streaming:** provider batches tokens every 200 ms (or 120 bytes) into one `CHUNK`.
- **Fairness:** one job at a time (scheduler), bounded queue (3), per-origin token bucket (e.g. 5 per 10 min),
  local user always first. Turning sharing off: stop ads, `ERROR(sharingDisabled)` to queued and running jobs.

### 7.5 Privacy

Opt-in on both sides ("Use AI from nearby devices" / "Share my AI with nearby devices", both default off).
Confirmation before sending: "This question will be processed on <contact name> (2 hops, unverified)".
Only the current question (+ RAG context) is sent — never chat history. Providers don't store remote prompts;
metrics record only sizes and timings. Relays see metadata (who talks to whom, sizes, timing), same as chat.

## 8. Phase 5 — Metrics, benchmark, tests, docs

- **Metrics** (`ai_metrics` table): model load time, TTFT, tokens/s, total latency, hops, failover events,
  battery % sampled at request boundaries (→ drop per 10 requests). CSV export from `AiDebugPage`.
- **Benchmark mode:** N fixed prompts from `ai_constants.dart`, run locally or via a chosen provider; outputs a
  Markdown table + CSV. Reproducing 1/2/3 hops on a desk: a **debug-only link allowlist** in `MeshNode` (ignore
  neighbours not in the list) to force a line topology without walking phones apart.
- **Unit tests:** chunker, front matter, KB hash/IDs, emergency detector, provider scoring, capability expiry,
  wire codecs (round-trip + malformed input), reorder buffer, request-part reassembly, dedup/idempotency,
  rate limit, timeouts + failover (fake clock), router flags (AI packets not buffered, existing types unchanged).
- **Integration test:** 4 real `MeshNode`s on `FakeRadio` (B—R—A, R—C), real crypto, `FakeInferenceEngine`;
  unlink A mid-stream → B finishes the answer from C; also cancel propagation and old-version-drop behaviour.
- **Docs:** README rewrite (features, Mermaid architecture, distributed inference, trade-offs, benchmark
  table, limitations, future work, GIF placeholders) and `DISTRIBUTED_INFERENCE.md` (formats, sequence diagrams
  for normal / failover / cancel).
- **Things only you can do:** run on real phones, fill benchmark numbers, record GIFs. I'll leave the tables with
  clearly marked `TBD` cells and a step-by-step measurement procedure.

## 9. Commit sequence (each: analyze + tests green)

1. `docs: add offline AI implementation plan`
2. `build: add flutter_edge_ai and device probes` (+ Flutter upgrade / minSdk change per decisions)
3. `feat(ai): settings, feature flag and model catalog`
4. `feat(ai): model download manager with storage and network checks`
5. `feat(ai): inference engine adapter and scheduler`
6. `feat(ai): assistant screen with streaming and emergency banner`
7. `feat(ai): catch-up summaries in chats` · 8. `feat(ai): smart replies`
9. `feat(ai): markdown chunker and knowledge ingestion` · 10. `feat(ai): RAG answers with source chips` · 11. `feat(ai): knowledge base screen`
12. `feat(mesh): AI packet types and router flags` · 13. `feat(ai): capability ads and provider selection`
14. `feat(ai): mesh inference provider` · 15. `feat(ai): mesh inference client with failover`
16. `test(ai): multi-node failover integration test`
17. `feat(ai): metrics, CSV export and benchmark mode` · 18. `docs: distributed inference design and README`

Each phase ends with a short summary and manual test steps.
