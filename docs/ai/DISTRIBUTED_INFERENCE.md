# Distributed inference over the mesh

A phone that cannot run a language model (too old, too little RAM, no model installed) can ask a
**nearby phone** that has one. The question and the streamed answer travel over the same
end-to-end encrypted BLE mesh as chat messages. There is no server and no internet.

Code: `lib/core/mesh/protocol/ai_payloads.dart` (wire formats), `lib/core/mesh/routing/mesh_router.dart`
(router flags), `lib/features/ai/data/mesh/` (provider, client, selection, reliability).
All numbers below come from `lib/core/constants/ai_constants.dart`.

---

## 1. Privacy rules

These hold by construction, and tests check them (`test/features/ai/privacy_invariants_test.dart`,
`assistant_and_knowledge_test.dart`):

| Rule | How it is enforced |
|---|---|
| Chat history never leaves the phone for AI | `AiRequest` has no field for history. "What did I miss?" and smart replies never call the mesh client. `data/mesh/**` must not import `features/chat`; a source-scan test checks this. |
| Only the typed question is sent | The request carries the question, knowledge-base chunk **ids** (or chunk text from the bundled public KB), and on failover the partial answer. |
| Providers keep nothing | Prompts and answers are never written to disk or logs. The response log for replays is in memory and expires after 10 min. Metrics store only sizes and timings. |
| Both sides opt in | "Use AI from nearby devices" and "Share my AI with nearby devices" are both off by default. The user confirms the provider before the question is sent. |
| Relays learn nothing about content | `AI` packets are AES-256-GCM sealed for the provider with the header as AAD. The message kind is *inside* the ciphertext, so a relay cannot tell a question from an answer. |
| The OS blocks uploads | The release APK has no `INTERNET` permission (`tools:node="remove"`, checked by `tool/check_release_permissions.sh`). |

Relays still see the same metadata as for chat: sender and recipient ids, packet sizes and timing.

## 2. Packet types

Two new mesh packet types. The protocol version stays 1. Older app versions drop unknown type
codes (`MeshPacket.decode` returns `null`), so they ignore AI traffic. They also **do not relay**
it, so a question cannot hop *through* a phone with an old app version.

| code | type | addressing | crypto | routing | store-carry-forward |
|---|---|---|---|---|---|
| 7 | `AI_CAPS` | broadcast, TTL 3 | public (like ANNOUNCE) | flooded | **no** (`isEphemeral`) |
| 8 | `AI` | unicast | AES-GCM pairwise, header as AAD | learned route, flood fallback (`isRouted`) | **no** (`isEphemeral`) |

AI packets are not buffered because a token stream replayed 20 minutes later is useless. They
follow learned routes because an answer streams several packets per second to one phone, and
flooding that would load every phone in range. A phone in the middle relays AI packets even if its
own AI is off (`MeshConstants.relayAiTraffic = true`).

### 2.1 `AI_CAPS`: "this phone shares its model"

```
capVer(1) flags(1) publicKey(32) modelId(str8) maxContext(u16)
battery(u8, 255 = unknown) queueLength(u8) queueCapacity(u8) kbHash(8) adSeq(u32)
[ttlSeconds(u16)]

flags: bit0 charging · bit1 accepting · bit2 can retrieve (has a KB embedding index)
```

- Sent every 30 s in the foreground and every 2 min in the background (screen off). Each ad is a
  small broadcast flooded up to 3 hops, so the background rate is 4× lower to save battery on
  every phone in range. A change such as the queue length or sharing turned off is sent at once,
  at most every 3 s.
- Each ad states its own lifetime, `ttlSeconds` = 2.5 × the sender's current interval (75 s on
  screen, 300 s in the background), so a provider whose screen is off doesn't vanish from tables
  between two ads. The field was appended later: older decoders ignore it, and ads without it
  are valid for 75 s. No ad lives longer than 5 min. A late ad with an older `adSeq` is ignored.
- The public key is checked against the sender id (`nodeId = SHA-256(pk)[0..8]`), just like an
  ANNOUNCE. A requester can then encrypt for a provider it has never chatted with.
- The hop count comes from the packet header. Newer versions may append fields, and older
  decoders ignore trailing bytes.

### 2.2 `AI`: the encrypted envelope

Payload = `senderPublicKey(32) || nonce(12) || ciphertext || mac(16)`, same layout as a chat
MESSAGE. The plaintext is:

```
aiVer(1) kind(1) requestId(16) attempt(1) body
```

`attempt` grows by one on every failover, so a late packet from an abandoned provider can be told
apart. Unknown kinds and a higher `aiVer` are dropped, which keeps the format forward compatible.

| kind | direction | body |
|---|---|---|
| 1 `REQUEST_PART` | R → P | `index(u8) count(u8) bytes(u16-len)`: one slice of a serialized `AiRequest` |
| 2 `ACCEPTED` | P → R | `queuePosition(u8)` |
| 3 `CHUNK` | P → R | `seq(u32) text(str16)`: `seq` starts at 0 and has no gaps |
| 4 `END` | P → R | `lastSeq+1(u32) outputTokens ttftMs generationMs queueMs (u32 each) modelId(str8) fromKb(u8) n(u8) [chunkId(8) title(str8) section(str8)]·n` |
| 5 `ERROR` | P → R | `code(u8) message(str8)` |
| 6 `CANCEL` | R → P | — |
| 7 `RESUME` | R → P | `fromSeq(u32)` |

Error codes. **Retry elsewhere**: `busy`, `rateLimited`, `sharingDisabled`, `modelUnavailable`,
`internal`. **Final**: `tooLarge`, `expired`, `hopLimit`, `cancelled`, `badRequest`.

### 2.3 The request and the 3.8 KB packet limit

A mesh packet is at most 3800 bytes: 255 fragments at the minimum BLE MTU. Four knowledge-base
chunks as text are ~6–8 KB, more in Cyrillic, so they do not fit in one packet. Two measures
handle this:

1. **RAG by reference.** If both phones bundle the same knowledge base (equal `kbHash`), the
   requester sends 8-byte chunk ids instead of text (~70 bytes instead of ~7 KB). The provider
   resolves them from its own copy.
2. **Multi-part requests.** The serialized request is split into ≤ 4 `REQUEST_PART`s of ≤ 3000
   bytes each. The provider reassembles them by `(origin, requestId)` and drops a partial request
   after 20 s.

```
createdAtMs(u64) maxTokens(u16) hopLimit(u8) prompt(str16) ragMode(u8)
  ragMode 1 refs:   kbHash(8) n(u8) chunkId(8)·n
  ragMode 3 inline: n(u8) [chunkId(8) title(str8) section(str8) text(str16)]·n
continuation(str16)
```

| `ragMode` | When |
|---|---|
| 0 `none` | No relevant chunk, or no knowledge base on either side |
| 1 `refs` | Requester retrieved locally, provider has the same KB |
| 2 `providerRetrieves` | Requester has no embedding model, provider has an index |
| 3 `inline` | Requester retrieved, but the KBs differ |

The origin is the authenticated sender id in the packet header, so the body does not repeat it.

## 3. Choosing a provider

`ProviderSelector` is a pure, deterministic function with unit tests.

**Excluded:** expired ads, `accepting = false`, full queue, farther than the hop limit (3),
battery < 20 % and not charging, and providers that already failed this question.

**Score (lower is better):**

```
10 · hops  +  15 · queueLength  +  batteryPenalty  +  retrievalPenalty
batteryPenalty   = charging ? 0 : (unknown ? 8 : (100 − battery%) / 5)
retrievalPenalty = 25 if the requester needs the provider to retrieve and it can't
```

Ties go to fewer hops, then to the lower node id, so every requester agrees.

## 4. Requester state machine

```
 send REQUEST ─► waiting ──ACCEPTED──► queued ──CHUNK──► streaming ──END──► done
      ▲             │ first-token timeout      │ inactivity timeout / ERROR
      └─ failover ◄─┴──────────────────────────┘   (next provider, same requestId,
                                                    attempt + 1, continuation)
```

| Timer | Value | Notes |
|---|---|---|
| First token | 25 s | + 30 s for every job ahead of us in the provider's queue (from `ACCEPTED`) |
| Inactivity | 15 s | Between chunks |
| Overall | 3 min | Whole question, all attempts |
| Gap | 3 s | A missing `seq` not filled in time → `RESUME(fromSeq)`, at most 3 times |
| Attempts | 3 | 1 + 2 failovers |

- **Ordering:** `ReorderBuffer` delivers chunks by `seq`, exactly once. Duplicates come from the
  flood fallback and reordering from different paths.
- **Isolation:** packets from anyone but the current provider, or from an older attempt, are
  ignored.
- **Failover with continuation:** the new provider receives the same `requestId`, `attempt + 1`
  and the text received so far (capped at 4000 bytes) as `continuation`. It continues the answer
  instead of restarting. The UI shows "Switched to <name>".
- **Cancel:** the user taps Stop → `CANCEL` to the current provider, which stops its model.

## 5. Provider behaviour

- **One generation at a time.** All AI work on a phone goes through one `InferenceScheduler`, with
  priority *local user > mesh request > smart replies*. The person holding the phone always comes
  first.
- **Bounded queue:** 3 waiting mesh jobs. When full, the provider sends `ERROR(busy)` and advertises
  `accepting = false`.
- **Rate limit:** a token bucket per origin of 5 requests, then one more every 2 min. It is checked
  after the other checks, so refused requests don't use up tokens.
- **Freshness:** requests older than 2 min get `ERROR(expired)`. Requests with `hopLimit` below the
  real hop count get `ERROR(hopLimit)`.
- **Idempotency:** jobs are keyed by `(origin, requestId)`. A duplicate request while the job runs
  gets `ACCEPTED` again. A duplicate after it finished is replayed from the in-memory response log
  (10 min, at most 20 entries). **A provider never runs the model twice for one request.**
- **Batching:** tokens are flushed into one `CHUNK` every 200 ms or once 600 bytes are waiting.
  Without this, one BLE packet per token would saturate the link.
- **Battery floor:** below 20 % and not charging, the provider advertises `accepting = false` and
  answers new requests with `ERROR(busy, "Battery low")`. Sharing can never drain a phone flat.
- **Wake lock only while working:** with the screen off, the provider holds a 30 s wake lock that
  is renewed with every chunk it sends, so the CPU doesn't sleep in the middle of an answer. An
  idle provider holds none.
- **Model stays loaded while sharing:** other phones get a fast first token. A phone that doesn't
  share unloads its model after 3 min idle (30 s in the background).
- **Turning sharing off:** the provider advertises `accepting = false` at once, sends
  `ERROR(sharingDisabled)` to every queued and running job, and stops advertising. Requesters fail
  over.
- **No chaining:** a provider never forwards a request to another provider, so request loops
  cannot happen. Packet loops are stopped by the router's seen-cache, as for chat.

## 6. Sequence diagrams

### 6.1 Normal answer, two hops

```mermaid
sequenceDiagram
    participant B as Requester B
    participant R as Relay R
    participant A as Provider A
    A-->>R: AI_CAPS (flood, TTL 3)
    R-->>B: AI_CAPS (hops = 1)
    Note over B: user confirms "processed on A (1 hop)"
    B->>R: AI[REQUEST_PART 0/1] (route learned from AI_CAPS)
    R->>A: AI[REQUEST_PART 0/1]
    A->>R: AI[ACCEPTED pos=0]
    R->>B: AI[ACCEPTED]
    loop every ≤200 ms
        A->>R: AI[CHUNK seq=n]
        R->>B: AI[CHUNK seq=n]
    end
    A->>R: AI[END lastSeq, stats, sources]
    R->>B: AI[END]
```

### 6.2 Failover mid-stream

```mermaid
sequenceDiagram
    participant B as Requester B
    participant A as Provider A
    participant C as Provider C
    B->>A: REQUEST (attempt 0)
    A->>B: ACCEPTED, CHUNK 0..4
    Note over A: walks out of range
    Note over B: 15 s without a chunk → inactivity timeout
    B--)A: CANCEL (best effort)
    B->>C: REQUEST (same requestId, attempt 1, continuation = text so far)
    C->>B: ACCEPTED, CHUNK 0..k (continues the answer)
    C->>B: END
    Note over B: late packets from A (attempt 0) are ignored
```

### 6.3 Cancel

```mermaid
sequenceDiagram
    participant B as Requester B
    participant A as Provider A
    B->>A: REQUEST
    A->>B: ACCEPTED, CHUNK 0..2
    Note over B: user taps Stop
    B->>A: CANCEL
    Note over A: scheduler cancels the job, model stops generating
```

## 7. Tests

| What | Where |
|---|---|
| Codecs: round trip, malformed input, unknown kinds, trailing bytes | `test/core/mesh/ai_protocol_test.dart` |
| Router: AI packets routed, not buffered; existing types unchanged | `test/core/mesh/ai_protocol_test.dart` |
| Scoring, capability expiry, reorder buffer, part reassembly, rate limit, timeouts and failover (fake clock) | `test/features/ai/distributed_logic_test.dart` |
| 4 real `MeshNode`s on a virtual radio (B—R—A, R—C), real crypto, fake model: answer, failover mid-stream, cancel propagation, idempotency, sharing switched off | `test/features/ai/mesh_inference_integration_test.dart` |
| Privacy: no mesh calls from chat features, no `features/chat` imports in `data/mesh`, no history on the wire | `test/features/ai/privacy_invariants_test.dart`, `assistant_and_knowledge_test.dart` |

## 8. Limitations

- **BLE throughput** (~10–20 KB/s per hop) is enough for streamed text, but each hop adds latency
  to the first token. Beyond 3 hops the wait is usually not worth it.
- **Old app versions** drop AI packets and do not relay them.
- **Metadata** is visible to relays, as for chat: who asks whom, when, and how much.
- **Trust:** a provider sees the question in plain text, since it has to run the model on it. The
  confirmation dialog says whether the provider is a verified contact.
- **No incentive mechanism.** Fairness relies on queue limits and rate limits, not payment or
  reputation.
- **Continuation quality** depends on the model: a small model sometimes repeats a sentence when it
  continues another model's partial answer.
