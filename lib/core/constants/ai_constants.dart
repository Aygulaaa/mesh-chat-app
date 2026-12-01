/// Tunable constants for the on-device AI and distributed inference.
///
/// Like `MeshConstants`, every number that trades latency, battery or
/// quality lives here so it can be tuned (and cited in the docs) in one place.
abstract final class AiConstants {
  // ---------------------------------------------------------------------------
  // Device requirements for running a model locally
  // ---------------------------------------------------------------------------
  /// LiteRT-LM needs Android 11 (API 30) and a 64-bit ARM CPU. Older phones
  /// keep every chat feature and can still use AI from a nearby phone.
  static const int minAndroidSdkForLocalAi = 30;

  /// Below this, running any model locally is not offered.
  static const int minRamMbForLocalAi = 3000;

  /// Below this, the 270M model is suggested instead of the default.
  static const int smallModelRamMb = 4500;

  /// Free space required before importing a model: size × this factor
  /// (the import copies the file, and the engine writes a small cache).
  static const double importDiskHeadroom = 1.3;

  // ---------------------------------------------------------------------------
  // Generation
  // ---------------------------------------------------------------------------
  /// Max tokens generated for one assistant answer.
  static const int maxAnswerTokens = 512;

  /// Conservative characters-per-token estimate used for prompt budgeting
  /// (Cyrillic and Turkmen tokenize worse than English, so err low).
  static const double charsPerToken = 3.0;

  /// Assistant turns replayed as context for a local answer (never sent to
  /// another phone — see docs/ai/PLAN.md §0).
  static const int maxHistoryTurns = 6;

  // ---------------------------------------------------------------------------
  // Knowledge base (RAG)
  // ---------------------------------------------------------------------------
  static const String knowledgeAssetDir = 'assets/knowledge/';

  /// Bump when the chunking algorithm changes: forces a re-index and changes
  /// the knowledge-base hash advertised to other phones.
  static const int chunkerVersion = 1;

  static const int chunkTargetTokens = 400;
  static const int chunkMaxTokens = 500;
  static const int chunkOverlapTokens = 50;

  /// Chunks retrieved per question.
  static const int retrievalTopK = 4;

  /// Minimum cosine similarity for a chunk to count as relevant, for
  /// EmbeddingGemma. Starting value: re-calibrate on a real phone with the
  /// "Retrieval test" on the Metrics & benchmark screen (procedure in
  /// README §11), per language if needed.
  static const double similarityThreshold = 0.35;

  // ---------------------------------------------------------------------------
  // Chats: "What did I miss?" and smart replies (local only)
  // ---------------------------------------------------------------------------
  /// Token budget of one map step when summarizing a long conversation.
  static const int summaryChunkTokens = 900;
  static const int summaryMaxTokens = 220;

  /// Without unread messages, "What did I miss?" recaps this many.
  static const int recapMessages = 40;

  static const int smartReplyContextMessages = 6;

  // ---------------------------------------------------------------------------
  // Battery
  // ---------------------------------------------------------------------------
  /// Free the model's memory after this long without work (on screen)…
  static const Duration modelIdleUnload = Duration(minutes: 3);

  /// …or after this long once the app is in the background. A phone that
  /// shares its AI keeps the model loaded.
  static const Duration modelIdleUnloadBackground = Duration(seconds: 30);

  /// Wake lock held while generating for someone in the background,
  /// renewed with every chunk sent.
  static const Duration providerWakeLock = Duration(seconds: 30);
  static const Duration smartReplyDebounce = Duration(milliseconds: 700);

  // ---------------------------------------------------------------------------
  // Distributed inference (Phase 4)
  // ---------------------------------------------------------------------------
  /// Capability ads: how often, how far, how long they stay valid. Each ad
  /// is a small broadcast flooded up to [capsPacketTtl] hops, so in the
  /// background (screen off) it is sent 4× less often. Every ad states its
  /// own lifetime ([capsLifetimeFactor] × interval) so requesters keep it
  /// between two ads.
  static const Duration capsInterval = Duration(seconds: 30);
  static const Duration capsBackgroundInterval = Duration(minutes: 2);
  static const double capsLifetimeFactor = 2.5;

  /// For ads that don't state a lifetime (older versions).
  static const Duration capsTtl = Duration(seconds: 75);

  /// Upper bound on any ad's lifetime: a provider that vanished is dropped
  /// after this at the latest (timeouts and failover cover the gap).
  static const Duration capsMaxTtl = Duration(minutes: 5);
  static const int capsPacketTtl = 3;

  /// Min gap between "something changed" ads (queue length, sharing off).
  static const Duration capsMinGap = Duration(seconds: 3);

  /// Providers farther than this are not used (also the packet TTL).
  static const int defaultHopLimit = 3;

  /// Never pick a provider below this battery level unless it is charging,
  /// and a provider this low stops accepting work by itself.
  static const int minProviderBattery = 20;

  /// Provider side: one job runs, at most this many wait.
  static const int providerQueueCapacity = 3;

  /// Per-origin token bucket on the provider.
  static const int rateLimitBurst = 5;
  static const Duration rateLimitRefill = Duration(minutes: 2);

  /// Requests older than this are rejected (stale or replayed).
  static const Duration requestMaxAge = Duration(minutes: 2);

  /// Partial multi-packet requests are dropped after this.
  static const Duration requestAssemblyTimeout = Duration(seconds: 20);

  /// How long a provider keeps a finished answer to replay it (idempotency:
  /// a repeated request is answered from here, never generated twice).
  static const Duration responseLogTtl = Duration(minutes: 10);
  static const int responseLogMaxEntries = 20;

  /// Token batching: one AI_RESPONSE_CHUNK at most every [chunkFlushInterval]
  /// or when [chunkFlushBytes] of text are waiting.
  static const Duration chunkFlushInterval = Duration(milliseconds: 200);
  static const int chunkFlushBytes = 600;

  /// Requester timeouts. The first-token timeout covers BLE latency, the
  /// provider's model load and its queue; `ACCEPTED` extends it by
  /// [perQueuedJobAllowance] per job ahead of us.
  static const Duration firstTokenTimeout = Duration(seconds: 25);
  static const Duration perQueuedJobAllowance = Duration(seconds: 30);
  static const Duration inactivityTimeout = Duration(seconds: 15);
  static const Duration overallTimeout = Duration(minutes: 3);

  /// A gap in `seq` that is not filled within this triggers AI_RESUME.
  static const Duration gapTimeout = Duration(seconds: 3);
  static const int maxResumes = 3;

  /// Max providers tried for one question (1 + failovers).
  static const int maxAttempts = 3;

  /// Continuation text sent to a failover provider is capped (UTF-8 bytes).
  static const int maxContinuationBytes = 4000;

  // ---------------------------------------------------------------------------
  // Benchmark
  // ---------------------------------------------------------------------------
  static const List<String> benchmarkPrompts = [
    'What should I do if someone is choking?',
    'How do I recognize heat stroke?',
    'What number do I call for an ambulance from a mobile phone?',
    'How can I save battery on a trip without mobile signal?',
    'Explain in two sentences how a mesh network works.',
  ];
}
