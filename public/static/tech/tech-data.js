/* Grounded reference data built from William Shakespeare's open demo journal
   (github.com/solpbc/william_journal, synthetic demo CC BY-NC 4.0, 2025-12-06 opening day)
   and solstone's open-source runtime crates and protocol specifications. */

(function () {
  var GH = "https://github.com/solpbc";
  var CRATE = GH + "/solstone-journal/tree/main/core/crates/solstone-core-";
  var DOC = GH + "/solstone-journal/blob/main/docs/";
  var WJ = GH + "/william_journal/blob/main/build/journal/";
  var WJ_TREE = GH + "/william_journal/tree/main/build/journal/";

  window.TECH_DATA = {
    journal: {
      name: "william_journal",
      license: "synthetic demo · CC BY-NC 4.0",
      markWords: "crablike · cosmos",
      day: "2025-12-06",
      dayCompact: "20251206",
      dayLabel: "Saturday, 6 December (Romeo and Juliet opening day)",
      repoUrl: GH + "/william_journal",
      dayTreeUrl: WJ_TREE + "chronicle/20251206",
      dayBytes: 736692,
      stats: {
        transcriptSessions: 2,
        transcriptSegments: 50,
        transcriptDurationSec: 674,
        perceptSessions: 5,
        perceptFrames: 9,
        perceptDurationSec: 610
      }
    },

    /* Verified public source groups (current main unless noted) */
    sources: {
      arrival: {
        label: "arrival, custody receipts & retention",
        code: [
          { name: "solstone-core-ingest-contract", url: CRATE + "ingest-contract" },
          { name: "solstone-core-ingest", url: CRATE + "ingest" },
          { name: "solstone-core-segment", url: CRATE + "segment" },
          { name: "solstone-core-retention", url: CRATE + "retention" },
          { name: "solstone-macos", url: GH + "/solstone-macos" },
          { name: "solstone-swift", url: GH + "/solstone-swift" },
          { name: "solstone-android", url: GH + "/solstone-android" }
        ],
        docs: [
          { name: "BODY_SEGMENTS.md", url: DOC + "BODY_SEGMENTS.md" },
          { name: "JOURNAL.md", url: DOC + "JOURNAL.md" }
        ],
        specimens: [
          { name: "talk/170500_720/stream.json", url: WJ + "chronicle/20251206/talk/170500_720/stream.json" },
          { name: "talk/170500_720/audio.jsonl", url: WJ + "chronicle/20251206/talk/170500_720/audio.jsonl" }
        ]
      },
      wire: {
        label: "private network, relay, solstone.me & push",
        code: [
          { name: "spl (relay & proto)", url: GH + "/spl" },
          { name: "spl-rust", url: GH + "/spl-rust" },
          { name: "spl-swift", url: GH + "/spl-swift" },
          { name: "solstone-core-spl", url: CRATE + "spl" },
          { name: "solstone-core-dns", url: CRATE + "dns" },
          { name: "solstone-core-push", url: CRATE + "push" },
          { name: "solstone-core-sol-link", url: CRATE + "sol-link" }
        ],
        docs: [
          { name: "spl/proto/framing.md", url: GH + "/spl/blob/main/proto/framing.md" },
          { name: "CONVEY.md", url: DOC + "CONVEY.md" },
          { name: "services.solstone.app", url: "https://services.solstone.app" }
        ],
        specimens: [
          { name: "chronicle/20251206/", url: WJ_TREE + "chronicle/20251206" }
        ]
      },
      disk: {
        label: "open folders & atomic replacement",
        code: [
          { name: "solstone-core-journal-io", url: CRATE + "journal-io" },
          { name: "solstone-core-format", url: CRATE + "format" },
          { name: "solstone-core-memory-original", url: CRATE + "memory-original" }
        ],
        docs: [
          { name: "JOURNAL_FILESYSTEM_CONTRACT.md", url: DOC + "JOURNAL_FILESYSTEM_CONTRACT.md" },
          { name: "journal-format-contract-maintenance.md", url: DOC + "journal-format-contract-maintenance.md" }
        ],
        specimens: [
          { name: "chronicle/20251206/", url: WJ_TREE + "chronicle/20251206" },
          { name: "202000_360/note_transcript.md", url: WJ + "chronicle/20251206/obsidian/202000_360/note_transcript.md" }
        ]
      },
      model: {
        label: "destination-free generation & confidential processing",
        code: [
          { name: "solstone-core-generate", url: CRATE + "generate" },
          { name: "solstone-core-generate-wire", url: CRATE + "generate-wire" },
          { name: "solstone-core-thinking", url: CRATE + "thinking" },
          { name: "solstone-core-spp-attest", url: CRATE + "spp-attest" },
          { name: "solstone-core-spp-ratls", url: CRATE + "spp-ratls" },
          { name: "solstone-core-nvattest-authority", url: CRATE + "nvattest-authority" },
          { name: "conf-proc/verifier.py", url: GH + "/conf-proc/blob/main/verifier.py" },
          { name: "conf-proc/ratls_gateway.py", url: GH + "/conf-proc/blob/main/ratls_gateway.py" }
        ],
        docs: [
          { name: "GENERATE.md", url: DOC + "GENERATE.md" },
          { name: "THINK.md", url: DOC + "THINK.md" },
          { name: "PROVIDERS.md", url: DOC + "PROVIDERS.md" },
          { name: "local-thinking-install.md", url: DOC + "local-thinking-install.md" },
          { name: "conf-proc/SECURITY.md", url: GH + "/conf-proc/blob/main/SECURITY.md" }
        ],
        specimens: []
      },
      search: {
        label: "SQLite FTS5, entity matching & scoped MCP audit",
        code: [
          { name: "solstone-core-indexer-query", url: CRATE + "indexer-query" },
          { name: "solstone-core-indexer-store", url: CRATE + "indexer-store" },
          { name: "solstone-core-facets", url: CRATE + "facets" },
          { name: "solstone-core-entity-matching", url: CRATE + "entity-matching" },
          { name: "solstone-core-possible-names", url: CRATE + "possible-names" },
          { name: "solstone-core-mcp-endpoint", url: CRATE + "mcp-endpoint" },
          { name: "solstone-core-mcp-audit", url: CRATE + "mcp-audit" },
          { name: "solstone-core-mcp-endpoint/src/oauth", url: CRATE + "mcp-endpoint/src/oauth" },
          { name: "solstone-core-social-memory", url: CRATE + "social-memory" }
        ],
        docs: [
          { name: "MCP_OAUTH.md", url: DOC + "MCP_OAUTH.md" },
          { name: "CORTEX.md", url: DOC + "CORTEX.md" },
          { name: "JOURNAL.md", url: DOC + "JOURNAL.md" },
          { name: "solstone.app/integrate", url: "https://solstone.app/integrate" }
        ],
        specimens: [
          { name: "mcp.agent/211500_1/interaction.json", url: WJ + "chronicle/20251206/mcp.agent/211500_1/interaction.json" },
          { name: "mcp.agent/211500_1/outcome.json", url: WJ + "chronicle/20251206/mcp.agent/211500_1/outcome.json" },
          { name: "talk/170500_720/talents/possible_names.json", url: WJ + "chronicle/20251206/talk/170500_720/talents/possible_names.json" }
        ]
      },
      releases: {
        label: "signed releases, dependency lockfile & site source",
        code: [
          { name: "solstone-transparency", url: GH + "/solstone-transparency" },
          { name: "solstone-core-update", url: CRATE + "update" },
          { name: "solstone-core-distribution", url: CRATE + "distribution" },
          { name: "core/Cargo.lock", url: GH + "/solstone-journal/blob/main/core/Cargo.lock" },
          { name: "solstone.app source", url: GH + "/solstone.app" }
        ],
        docs: [
          { name: "trust.solstone.app", url: "https://trust.solstone.app" },
          { name: "release-evidence-contract.md", url: DOC + "release-evidence-contract.md" },
          { name: "solstone.app/releases", url: "https://solstone.app/releases" }
        ],
        specimens: []
      },
      audio: {
        label: "local audio perception & speaker similarity",
        code: [
          { name: "solstone-core-vad-analyze", url: CRATE + "vad-analyze" },
          { name: "solstone-core-observe-audio", url: CRATE + "observe-audio" },
          { name: "solstone-core-transcribe", url: CRATE + "transcribe" },
          { name: "solstone-core-speakers-onnx", url: CRATE + "speakers-onnx" },
          { name: "solstone-core-speakers-analyze", url: CRATE + "speakers-analyze" },
          { name: "solstone-core-speaker-id", url: CRATE + "speaker-id" },
          { name: "solstone-core-speaker-resolve", url: CRATE + "speaker-resolve" }
        ],
        docs: [
          { name: "OBSERVE.md", url: DOC + "OBSERVE.md" },
          { name: "transcribe-failure-and-telemetry.md", url: DOC + "transcribe-failure-and-telemetry.md" }
        ],
        specimens: [
          { name: "talk/084000_600/audio.jsonl", url: WJ + "chronicle/20251206/talk/084000_600/audio.jsonl" },
          { name: "talk/084000_600/audio.flac", url: WJ + "chronicle/20251206/talk/084000_600/audio.flac" },
          { name: "audio/voiceprints.json", url: GH + "/william_journal/blob/main/audio/voiceprints.json" }
        ]
      },
      dhash: {
        label: "64-bit perceptual dHash winnowing + local ONNX OCR text gate",
        code: [
          { name: "solstone-core-describe", url: CRATE + "describe" },
          { name: "solstone-core-depict", url: CRATE + "depict" },
          { name: "solstone-core-grab", url: CRATE + "grab" }
        ],
        docs: [
          { name: "OBSERVE.md", url: DOC + "OBSERVE.md" },
          { name: "SCREEN_CATEGORIES.md", url: DOC + "SCREEN_CATEGORIES.md" }
        ],
        specimens: [
          { name: "20251205/desk/193000_300/stream.json", url: WJ + "chronicle/20251205/desk/193000_300/stream.json" },
          { name: "20251205/desk/193000_300/screenshot_screen.jsonl", url: WJ + "chronicle/20251205/desk/193000_300/screenshot_screen.jsonl" },
          { name: "desktop/index.html", url: GH + "/william_journal/blob/main/desktop/index.html" }
        ]
      },
      memo: {
        label: "memoized daily coverage & WriteIntent gate",
        code: [
          { name: "solstone-core-processing-record", url: CRATE + "processing-record" },
          { name: "solstone-core-talent-runtime", url: CRATE + "talent-runtime" },
          { name: "solstone-core-cortex", url: CRATE + "cortex" }
        ],
        docs: [
          { name: "CORTEX.md", url: DOC + "CORTEX.md" },
          { name: "PROMPT_TEMPLATES.md", url: DOC + "PROMPT_TEMPLATES.md" }
        ],
        specimens: [
          { name: "chronicle/20251206/stats.json", url: WJ + "chronicle/20251206/stats.json" }
        ]
      },
      graph: {
        label: "entity salience & 90-day half-life",
        code: [
          { name: "solstone-core-indexer-query", url: CRATE + "indexer-query" },
          { name: "solstone-core-indexer-store", url: CRATE + "indexer-store" },
          { name: "solstone-core-entity-matching", url: CRATE + "entity-matching" },
          { name: "solstone-core-facets", url: CRATE + "facets" }
        ],
        docs: [
          { name: "CORTEX.md", url: DOC + "CORTEX.md" },
          { name: "JOURNAL.md", url: DOC + "JOURNAL.md" }
        ],
        specimens: [
          { name: "facets/company/activities/20251206.jsonl", url: WJ + "facets/company/activities/20251206.jsonl" }
        ]
      },
      rig: {
        label: "optional services, encrypted restic backup & DIY",
        code: [
          { name: "solstone-core-backup", url: CRATE + "backup" },
          { name: "solstone-core-backup-runtime", url: CRATE + "backup-runtime" },
          { name: "solstone-core-backup-cli", url: CRATE + "backup-cli" },
          { name: "solstone family README", url: GH + "/solstone/blob/main/README.md" }
        ],
        docs: [
          { name: "services.solstone.app", url: "https://services.solstone.app" },
          { name: "INSTALL.md", url: GH + "/solstone/blob/main/INSTALL.md" },
          { name: "solpbc.org/privacy", url: "https://solpbc.org/privacy" }
        ],
        specimens: []
      }
    },

    /* Eight recorded stops from William's December 6 journal */
    timeline: [
      {
        id: "t0840",
        slug: "0840",
        time: "08:40",
        stream: "talk",
        path: "chronicle/20251206/talk/084000_600/audio.jsonl",
        ghUrl: WJ + "chronicle/20251206/talk/084000_600/audio.jsonl",
        facet: "household",
        title: "opening morning, church hat",
        rawKind: "recorded FLAC audio & transcript · 4 speakers · 42.4 s playable excerpt",
        rawPreview: "Dorcas Ansell: \"I am going, Master Shakespeare. Church hat. I have never been inside a playhouse...\" William: \"The yard is full by one, if the cold holds. I am glad of the hat, and I am not selling you a sermon about it.\"",
        derivedPath: "chronicle/20251206/talk/084000_600/audio.jsonl",
        derivedUrl: WJ + "chronicle/20251206/talk/084000_600/audio.jsonl",
        derivedPreview: "FireRedVAD scored 4,238 ten-millisecond frames and WeSpeaker ResNet34-256 separated Dorcas Ansell, William Shakespeare, Alse Pinder, and Gillis Verbeke locally on disk.",
        imgKey: null
      },
      {
        id: "t1400",
        slug: "1400",
        time: "14:00",
        stream: "import.image",
        path: "chronicle/20251206/import.image/140000_0/original.jpg",
        ghUrl: WJ + "chronicle/20251206/import.image/140000_0/original.jpg",
        facet: "company",
        title: "the fastening",
        rawKind: "embedded WebP preview of 199 KB source JPEG",
        rawPreview: "recorded photo of Nick's hand tightening a fastening backstage before the first afternoon of Romeo.",
        derivedPath: "facets/company/activities/20251206.jsonl",
        derivedUrl: WJ + "facets/company/activities/20251206.jsonl",
        derivedPreview: "activity #photo_140000_0: \"You saw his hand close what he could reach. Yesterday's hook stayed yesterday's.\" linked entities: William Shakespeare, Nick Sorrell.",
        imgKey: "fastening"
      },
      {
        id: "t1415",
        slug: "1415",
        time: "14:15",
        stream: "import.image",
        path: "chronicle/20251206/import.image/141500_0/image_transcript.md",
        ghUrl: WJ + "chronicle/20251206/import.image/141500_0/image_transcript.md",
        facet: "company",
        title: "two housholds",
        rawKind: "recorded image & description · 14:15",
        rawPreview: "\"You began the play with the one line, in a full yard. You saw the hat and did not go to it. Then the play went on past the opening.\"",
        derivedPath: "facets/company/activities/20251206.jsonl",
        derivedUrl: WJ + "facets/company/activities/20251206.jsonl",
        derivedPreview: "activity #photo_141500_0: linked William Shakespeare, Mistress Dorcas Ansell (visible in church hat), and Alse Pinder under the company facet.",
        imgKey: null
      },
      {
        id: "t1620",
        slug: "1620",
        time: "16:20",
        stream: "import.image",
        path: "chronicle/20251206/import.image/162000_0/original.jpg",
        ghUrl: WJ + "chronicle/20251206/import.image/162000_0/original.jpg",
        facet: "company",
        title: "torches, and the bier",
        rawKind: "embedded WebP preview of 195 KB source JPEG (1200x896)",
        rawPreview: "demo chronicle photo stored at import.image/162000_0/original.jpg beside image_meta.json.",
        derivedPath: "chronicle/20251206/import.image/162000_0/image_transcript.md",
        derivedUrl: WJ + "chronicle/20251206/import.image/162000_0/image_transcript.md",
        derivedPreview: "verbatim model-derived image_transcript.md: \"Four o'clock in December: torches on the stage, a small figure laid on a tomb-bier, the yard's faces lifted.\"",
        imgKey: "torches"
      },
      {
        id: "t1705",
        slug: "1705",
        time: "17:05",
        stream: "talk",
        path: "chronicle/20251206/talk/170500_720/audio.jsonl",
        ghUrl: WJ + "chronicle/20251206/talk/170500_720/audio.jsonl",
        facet: "company",
        title: "sharers' reckoning",
        rawKind: "audio transcript · 720 s segment · seq 730",
        rawPreview: "Heminges: \"Twelve pound thirteen... The share is forty shillings. I am saying both. I am not making the one out of the other.\" Kemp: \"Forty shillings is a man's share, John, and twelve pound thirteen is a house.\"",
        derivedPath: "facets/company/activities/20251206.jsonl",
        derivedUrl: WJ + "facets/company/activities/20251206.jsonl",
        derivedPreview: "activity #meeting_170500_720: \"You heard the box and the share and left them side by side.\" the local audio pipeline transcribed speech and clustered voices; the possible-names step then wrote candidate name offers to talents/possible_names.json through the thinking lane.",
        imgKey: null
      },
      {
        id: "t1800",
        slug: "1800",
        time: "18:00",
        stream: "import.image",
        path: "chronicle/20251206/import.image/180000_0/original.jpg",
        ghUrl: WJ + "chronicle/20251206/import.image/180000_0/original.jpg",
        facet: "household",
        title: "the moon, from the gate",
        rawKind: "embedded WebP preview of 183 KB source JPEG",
        rawPreview: "from the Theatre gate, the full moon over Shoreditch church.",
        derivedPath: "chronicle/20251206/import.image/180000_0/image_transcript.md",
        derivedUrl: WJ + "chronicle/20251206/import.image/180000_0/image_transcript.md",
        derivedPreview: "grouped under the household facet for the evening walk; JPEG sits beside image_meta.json in this demo chronicle.",
        imgKey: "moon"
      },
      {
        id: "t2020",
        slug: "2020",
        time: "20:20",
        stream: "obsidian",
        path: "chronicle/20251206/obsidian/202000_360/note_transcript.md",
        ghUrl: WJ + "chronicle/20251206/obsidian/202000_360/note_transcript.md",
        facet: "household",
        title: "Saturday night note",
        rawKind: "Markdown note · 1.2 KB",
        rawPreview: "\"Saturday night. She was ahead of me. At the door she said, 'Good night.' Nothing else. Forty shillings in the pouch, the week's share. The boxes were twelve pound thirteen.\"",
        derivedPath: "chronicle/20251206/stats.json",
        derivedUrl: WJ + "chronicle/20251206/stats.json",
        derivedPreview: "indexed into local SQLite FTS5; evidence_revision hashes track which daily coverage units need recomputation when this note changes.",
        imgKey: null
      },
      {
        id: "t2115",
        slug: "2115",
        time: "21:15",
        stream: "mcp.agent",
        path: "chronicle/20251206/mcp.agent/211500_1/interaction.json",
        ghUrl: WJ + "chronicle/20251206/mcp.agent/211500_1/interaction.json",
        facet: "company",
        title: "Claude search + save_memory",
        rawKind: "MCP OAuth 2.1 · 1 search + 1 memory write",
        rawPreview: "21:15: Claude called search('forty shillings share') and received 1 company hit (#meeting_170500_720). 21:16: Claude saved a note into its own agent-memory silo.",
        derivedPath: "chronicle/20251206/mcp.agent/211500_1/outcome.json",
        derivedUrl: WJ + "chronicle/20251206/mcp.agent/211500_1/outcome.json",
        derivedPreview: "interaction.json logged before execution, outcome.json after completion; agent memory stays separated from William's chronicle.",
        imgKey: null
      }
    ],

    /* Five-utterance excerpt from talk/170500_720 for real in-browser SHA-256 hashing */
    segmentPayload: JSON.stringify({
      stream: "talk",
      day: "20251206",
      segment: "170500_720",
      prev_day: "20251206",
      prev_segment: "084000_600",
      seq: 730,
      utterances: [
        { t: "17:05:00", speaker: "John Heminges", text: "Before anyone spends a triumph, the boxes. I have them here, and I will say the figure once. Twelve pound thirteen." },
        { t: "17:05:14", speaker: "William Shakespeare", text: "Twelve pound thirteen. The second of October was eleven pound six, for Richard. This is above it." },
        { t: "17:05:28", speaker: "John Heminges", text: "It is above it. It is the year's best house. The share is forty shillings. I am saying both. I am not making the one out of the other." },
        { t: "17:05:44", speaker: "Will Kemp", text: "Forty shillings is a man's share, John, and twelve pound thirteen is a house." },
        { t: "17:05:58", speaker: "John Heminges", text: "Eight forties are sixteen pound. Twelve pound thirteen is two hundred and fifty-three shillings. Sixteen pound does not come out of two hundred and fifty-three." }
      ]
    }, null, 2),

    /* Verbatim stream.json + possible_names.json + activity record from william_journal */
    specimens: {
      streamJson: "{\"stream\":\"talk\",\"prev_day\":\"20251206\",\"prev_segment\":\"084000_600\",\"seq\":730}",
      streamJsonUrl: WJ + "chronicle/20251206/talk/170500_720/stream.json",
      possibleNamesJson: JSON.stringify({
        schema: "solstone-possible-names-v1",
        talent_version: "possible-names-v1-william-demo",
        source: {
          file: "audio.jsonl",
          sha256: "f529cd6f010d638e58f9f46c26ae4d3da36e0ea3167bec2197d266abe5f32894"
        },
        entries: [
          { sentence: 6, start_byte: 139, end_byte: 147, heard: "Humphrey", entity_id: "humphrey_larkham", name: "Humphrey Larkham" },
          { sentence: 10, start_byte: 77, end_byte: 89, heard: "A church hat", entity_id: "dorcas_ansell", name: "Mistress Dorcas Ansell" }
        ]
      }, null, 2),
      possibleNamesUrl: WJ + "chronicle/20251206/talk/170500_720/talents/possible_names.json",
      activity1705Json: JSON.stringify({
        id: "meeting_170500_720",
        day: "20251206",
        facet: "company",
        stream: "talk",
        title: "Heard twelve pound thirteen and a forty-shilling share",
        segments: ["170500_720"],
        story: {
          body: "You heard the box and the share and left them side by side. Heminges showed why a straight division will not fit. Margery reported the church hat and refused a clever line. You took the forty shillings and did not count the coffer.",
          topics: ["£12 13s", "40s", "£11 6s", "no division", "the church hat on the stair"]
        }
      }, null, 2),
      activity1705Url: WJ + "facets/company/activities/20251206.jsonl"
    },

    /* Platform safeguards for Bench 1 */
    platformGuards: {
      mac: {
        title: "the solstone app for mac",
        repoName: "solstone-macos",
        repoUrl: GH + "/solstone-macos",
        points: [
          "screen and microphone access are gated by macos System Settings (TCC); turning either off revokes intake at the OS boundary.",
          "audio segments land in a local staging queue on your SSD and clear only after the journal returns a receipt carrying the matching SHA-256 digest.",
          "menu-bar pause suspends intake in one click without stopping your journal or closing MCP connections."
        ]
      },
      ios: {
        title: "the solstone app for iPhone and iPad",
        repoName: "solstone-swift",
        repoUrl: GH + "/solstone-swift",
        points: [
          "pending segments use iOS Complete-Until-First-Unlock file protection (protected at rest after restart until first device unlock so background sync can resume once unlocked).",
          "if cellular or Wi-Fi drops mid-transfer, the queued segment stays on the phone until the desk journal returns a receipt carrying that exact segment's SHA-256 digest.",
          "push notifications seal a short notification payload (title, body, open) inside a 1,053-byte AEAD envelope routed through a push hop sol pbc runs on Cloudflare's network before APNs; neither hop can read the plaintext."
        ]
      },
      android: {
        title: "the solstone app for Android",
        repoName: "solstone-android",
        repoUrl: GH + "/solstone-android",
        points: [
          "active voice intake runs as an explicit Android foreground service with a persistent system notification and OS microphone indicator.",
          "the local queue retries with backoff over LAN, your own VPN, or private network; matching retries return an idempotent receipt rather than creating second copies.",
          "push notifications use direct RFC 8291 Web Push (sol pbc stays out of the path) carrying the same 1,053-byte AEAD envelope; Google's push service sees only ciphertext and delivery metadata."
        ]
      }
    },

    /* 18 public excerpts across all 4 facets for real in-browser BM25-style ranking */
    corpus: [
      {
        id: "meeting_170500_720",
        day: "2025-12-06",
        time: "17:05",
        facet: "company",
        stream: "talk",
        path: "chronicle/20251206/talk/170500_720/audio.jsonl",
        ghUrl: WJ + "chronicle/20251206/talk/170500_720/audio.jsonl",
        title: "sharers' reckoning after Romeo opening",
        text: "John Heminges read the boxes: twelve pound thirteen, the year's best house above eleven pound six for Richard. The share is forty shillings. Will Kemp pressed the arithmetic; Heminges replied eight forties are sixteen pound, which does not come out of two hundred and fifty-three shillings."
      },
      {
        id: "photo_141500_0",
        day: "2025-12-06",
        time: "14:15",
        facet: "company",
        stream: "import.image",
        path: "chronicle/20251206/import.image/141500_0/image_transcript.md",
        ghUrl: WJ + "chronicle/20251206/import.image/141500_0/image_transcript.md",
        title: "opening prologue in the Theatre yard",
        text: "You walked out alone and spoke the first words: Two housholds both alike in dignitie. The yard had been full since one. Mistress Dorcas Ansell sat in the lower gallery in her church hat with Alse Pinder beside her."
      },
      {
        id: "photo_140000_0",
        day: "2025-12-06",
        time: "14:00",
        facet: "company",
        stream: "import.image",
        path: "chronicle/20251206/import.image/140000_0/original.jpg",
        ghUrl: WJ + "chronicle/20251206/import.image/140000_0/original.jpg",
        title: "the fastening backstage",
        text: "Nick Sorrell tightened a fastening himself before the first afternoon of Romeo and Juliet. Yesterday's hook stayed yesterday's."
      },
      {
        id: "photo_162000_0",
        day: "2025-12-06",
        time: "16:20",
        facet: "company",
        stream: "import.image",
        path: "chronicle/20251206/import.image/162000_0/image_transcript.md",
        ghUrl: WJ + "chronicle/20251206/import.image/162000_0/image_transcript.md",
        title: "torches, and the bier",
        text: "Four o'clock in December: torches on the stage, a small figure laid on a tomb-bier, the yard's faces lifted toward the light."
      },
      {
        id: "talk_burbage_cast",
        day: "2025-12-06",
        time: "08:40",
        facet: "company",
        stream: "talk",
        path: "chronicle/20251206/talk/084000_600/audio.jsonl",
        ghUrl: WJ + "chronicle/20251206/talk/084000_600/audio.jsonl",
        title: "morning check with Richard Burbage and Cuthbert Burbage",
        text: "Richard Burbage walked through the balcony cue while Cuthbert Burbage checked the yard rails and the gallery doors before noon. Augustine Phillips brought the prompt book."
      },
      {
        id: "company_oct22_crosby",
        day: "2025-10-22",
        time: "15:10",
        facet: "company",
        stream: "desk",
        path: "chronicle/20251022/ (earlier day excerpt)",
        ghUrl: WJ_TREE + "chronicle",
        title: "Crosby Place and autumn takings",
        text: "Saw Crosby Place from the corner of the lane. Reviewed the October ledger with John Heminges: eleven pound six on the second of October for Richard."
      },
      {
        id: "company_humphrey_name",
        day: "2025-12-06",
        time: "17:12",
        facet: "company",
        stream: "talk",
        path: "chronicle/20251206/talk/170500_720/talents/possible_names.json",
        ghUrl: WJ + "chronicle/20251206/talk/170500_720/talents/possible_names.json",
        title: "Humphrey mentioned at the tiring-house door",
        text: "Heard Humphrey called near the tiring-house door during the reckoning; candidate match offered for Humphrey Larkham."
      },
      {
        id: "writing_bear_questions",
        day: "2025-03-27",
        time: "21:30",
        facet: "writing",
        stream: "obsidian",
        path: "chronicle/20250327/ (earlier day excerpt)",
        ghUrl: WJ_TREE + "chronicle",
        title: "at the Bear: crown and comedy questions",
        text: "At the Bear. The parcel is tied again. Questions, not a speech. Who stands by when a crown goes from one hand to another? Does a comedy end where the marriages are, or where the oaths break?"
      },
      {
        id: "writing_prologue_draft",
        day: "2025-11-18",
        time: "22:15",
        facet: "writing",
        stream: "obsidian",
        path: "chronicle/20251118/ (earlier day excerpt)",
        ghUrl: WJ_TREE + "chronicle",
        title: "fourteen lines for Verona prologue",
        text: "Cut the fourth quatrain back to two households both alike in dignity. Let the chorus carry the ending upfront so the yard listens for how rather than whether."
      },
      {
        id: "writing_kemp_jig",
        day: "2025-11-29",
        time: "19:40",
        facet: "writing",
        stream: "obsidian",
        path: "chronicle/20251129/ (earlier day excerpt)",
        ghUrl: WJ_TREE + "chronicle",
        title: "notes on Kemp's closing jig",
        text: "Will Kemp wants an extra verse on the jig after tragedy. Keep the comic turn clean after the bier clears so the house leaves breathing."
      },
      {
        id: "household_note_2020",
        day: "2025-12-06",
        time: "20:20",
        facet: "household",
        stream: "obsidian",
        path: "chronicle/20251206/obsidian/202000_360/note_transcript.md",
        ghUrl: WJ + "chronicle/20251206/obsidian/202000_360/note_transcript.md",
        title: "Saturday night at the door",
        text: "Saturday night. She was ahead of me. At the door she said, Good night. Nothing else. I am not writing the nothing else into a meaning. Forty shillings in the pouch, the week's share. The boxes were twelve pound thirteen."
      },
      {
        id: "household_moon_gate",
        day: "2025-12-06",
        time: "18:00",
        facet: "household",
        stream: "import.image",
        path: "chronicle/20251206/import.image/180000_0/original.jpg",
        ghUrl: WJ + "chronicle/20251206/import.image/180000_0/original.jpg",
        title: "the moon over Shoreditch church",
        text: "From the Theatre gate, the full moon rose pale over Shoreditch church on the cold walk back to lodgings."
      },
      {
        id: "household_apples_sill",
        day: "2025-10-22",
        time: "07:15",
        facet: "household",
        stream: "obsidian",
        path: "chronicle/20251022/ (earlier day excerpt)",
        ghUrl: WJ_TREE + "chronicle",
        title: "apples on the sill",
        text: "Woke to the apples on the sill in Bishopsgate. Put the candle out before first light and walked past Crosby Place."
      },
      {
        id: "household_edmund_letter",
        day: "2025-11-12",
        time: "19:05",
        facet: "household",
        stream: "obsidian",
        path: "chronicle/20251112/ (earlier day excerpt)",
        ghUrl: WJ_TREE + "chronicle",
        title: "Edmund's boots and lodging rent",
        text: "Set aside twelve shillings for Edmund Shakespeare's winter coat and the Shoreditch lodging rent."
      },
      {
        id: "stratford_oxford_miles",
        day: "2025-03-27",
        time: "19:45",
        facet: "stratford",
        stream: "talk",
        path: "chronicle/20250327/ (earlier day excerpt)",
        ghUrl: WJ_TREE + "chronicle",
        title: "dark miles past Oxford toward Anne",
        text: "On the dark miles past Oxford you said that sixty-odd miles were behind you, and that you had forgotten what you meant to say to Anne. You were glad of it."
      },
      {
        id: "stratford_pew_boats",
        day: "2025-08-10",
        time: "14:30",
        facet: "stratford",
        stream: "obsidian",
        path: "chronicle/20250810/obsidian/003500_720/note_transcript.md",
        ghUrl: WJ + "chronicle/20250810/obsidian/003500_720/note_transcript.md",
        title: "Stratford Sunday pew and three boats in the reeds",
        text: "You sat in the usual pew with Anne and your mother. Your father was not there. Later you had them take the three boats out of the reeds. Judith would not call the resting one a loss. Susanna kept the book shut."
      },
      {
        id: "stratford_anne_orchard",
        day: "2025-08-12",
        time: "09:20",
        facet: "stratford",
        stream: "obsidian",
        path: "chronicle/20250812/ (earlier day excerpt)",
        ghUrl: WJ_TREE + "chronicle",
        title: "Anne and the late orchard plums",
        text: "Anne sorted the late plums along the Henley Street wall while Susanna checked the linen list before the road back to London."
      },
      {
        id: "stratford_hamnet_reed",
        day: "2025-08-11",
        time: "16:10",
        facet: "stratford",
        stream: "desk",
        path: "chronicle/20250811/ (earlier day excerpt)",
        ghUrl: WJ_TREE + "chronicle",
        title: "Stratford lease ledger and Avon meadow",
        text: "Reviewed the Stratford house repairs with Anne Shakespeare and left forty shillings in silver for autumn firewood before riding east."
      }
    ],

    /* Owner-only entity registry matching solstone-core-entity-matching's 8 tiers
       (Exact, CaseInsensitive, Email, Slug, FirstWord, TokenSubset, Prefix, Fuzzy) */
    entities: [
      { id: "anne_shakespeare", name: "Anne Shakespeare", aka: ["Anne", "Anne Hathaway"], emails: ["anne@henley-street.example"], facet: "stratford", role: "wife, Stratford" },
      { id: "john_heminges", name: "John Heminges", aka: ["Heminges", "John"], emails: ["heminges@chamberlains.example"], facet: "company", role: "sharer & boxkeeper" },
      { id: "richard_burbage", name: "Richard Burbage", aka: ["Dick Burbage", "Dick"], emails: ["richard@theatre.example"], facet: "company", role: "lead player" },
      { id: "cuthbert_burbage", name: "Cuthbert Burbage", aka: ["Cuthbert"], emails: ["cuthbert@theatre.example"], facet: "company", role: "Theatre proprietor" },
      { id: "will_kemp", name: "Will Kemp", aka: ["Kemp"], emails: [], facet: "company", role: "sharer & clown" },
      { id: "dorcas_ansell", name: "Mistress Dorcas Ansell", aka: ["Mistress Ansell", "Mrs Ansell", "Dorcas"], emails: [], facet: "household", role: "Shoreditch neighbor" },
      { id: "humphrey_larkham", name: "Humphrey Larkham", aka: [], emails: [], facet: "company", role: "tiring-house contact (candidate offer)" },
      { id: "nick_sorrell", name: "Nick Sorrell", aka: ["Nick"], emails: [], facet: "company", role: "stagehand" },
      { id: "alse_pinder", name: "Alse Pinder", aka: ["Alse"], emails: [], facet: "household", role: "gallery companion" },
      { id: "augustine_phillips", name: "Augustine Phillips", aka: ["Phillips"], emails: [], facet: "company", role: "sharer" },
      { id: "edmund_shakespeare", name: "Edmund Shakespeare", aka: ["Edmund"], emails: [], facet: "household", role: "younger brother" }
    ],

    /* Real December 6 files for Bench 3 (tree preview) and Trace Stage 3 (specimen browser) */
    dec6Files: [
      {
        slug: "fastening",
        path: "chronicle/20251206/import.image/140000_0/original.jpg",
        ghUrl: WJ + "chronicle/20251206/import.image/140000_0/original.jpg",
        kind: "original",
        rebuildKind: "immutable",
        size: "199 KB",
        role: "demo chronicle JPEG, untouched by derived rebuild",
        preview: "[JPEG photo: Nick's hand tightening a fastening backstage · 14:00]\nimage_meta.json sits beside original.jpg; rebuilding derived files never alters chronicle entries."
      },
      {
        slug: "torches",
        path: "chronicle/20251206/import.image/162000_0/original.jpg",
        ghUrl: WJ + "chronicle/20251206/import.image/162000_0/original.jpg",
        kind: "original",
        rebuildKind: "immutable",
        size: "195 KB",
        role: "demo chronicle JPEG, untouched by derived rebuild",
        preview: "[JPEG photo: Four o'clock in December, torches on the stage, tomb-bier · 16:20]\nverbatim image_transcript.md: \"Four o'clock in December: torches on the stage, a small figure laid on a tomb-bier, the yard's faces lifted.\""
      },
      {
        slug: "reckoning",
        path: "chronicle/20251206/talk/170500_720/audio.jsonl",
        ghUrl: WJ + "chronicle/20251206/talk/170500_720/audio.jsonl",
        kind: "original",
        rebuildKind: "immutable",
        size: "14.8 KB",
        role: "timestamped transcript evidence (not raw audio), input to FTS5 & facets",
        preview: "{\"t\":0,\"speaker\":\"John Heminges\",\"text\":\"Before anyone spends a triumph, the boxes. I have them here, and I will say the figure once. Twelve pound thirteen.\"}\n{\"t\":14,\"speaker\":\"William Shakespeare\",\"text\":\"Twelve pound thirteen. The second of October was eleven pound six, for Richard. This is above it.\"}\n{\"t\":28,\"speaker\":\"John Heminges\",\"text\":\"It is above it. It is the year's best house. The share is forty shillings. I am saying both. I am not making the one out of the other.\"}\n{\"t\":44,\"speaker\":\"Will Kemp\",\"text\":\"Forty shillings is a man's share, John, and twelve pound thirteen is a house.\"}"
      },
      {
        slug: "stream",
        path: "chronicle/20251206/talk/170500_720/stream.json",
        ghUrl: WJ + "chronicle/20251206/talk/170500_720/stream.json",
        kind: "original",
        rebuildKind: "immutable",
        size: "79 B",
        role: "sequence chain link inside the segment folder",
        preview: "{\"stream\":\"talk\",\"prev_day\":\"20251206\",\"prev_segment\":\"084000_600\",\"seq\":730}"
      },
      {
        slug: "note",
        path: "chronicle/20251206/obsidian/202000_360/note_transcript.md",
        ghUrl: WJ + "chronicle/20251206/obsidian/202000_360/note_transcript.md",
        kind: "original",
        rebuildKind: "immutable",
        size: "1.2 KB",
        role: "plain Markdown note from Obsidian, readable in any text editor",
        preview: "Saturday night. She was ahead of me. At the door she said, 'Good night.' Nothing else. I am not writing the nothing else into a meaning.\n\nForty shillings in the pouch, the week's share. The boxes were twelve pound thirteen."
      },
      {
        slug: "interaction",
        path: "chronicle/20251206/mcp.agent/211500_1/interaction.json",
        ghUrl: WJ + "chronicle/20251206/mcp.agent/211500_1/interaction.json",
        kind: "original",
        rebuildKind: "immutable",
        size: "532 B",
        role: "start log written before Claude's search runs",
        preview: "{\n  \"schema\": 3,\n  \"agent_identity\": \"Claude\",\n  \"timestamp\": \"2025-12-06T21:15:00Z\",\n  \"tool_name\": \"search\",\n  \"connection\": \"demo-oauth-connection-id\",\n  \"request\": { \"arguments\": { \"query\": \"forty shillings share\" } }\n}"
      },
      {
        slug: "outcome",
        path: "chronicle/20251206/mcp.agent/211500_1/outcome.json",
        ghUrl: WJ + "chronicle/20251206/mcp.agent/211500_1/outcome.json",
        kind: "original",
        rebuildKind: "immutable",
        size: "294 B",
        role: "completion record written after reply; if absent, completion is unknown",
        preview: "{\n  \"schema\": 1,\n  \"timestamp\": \"2025-12-06T21:15:00Z\",\n  \"outcome\": \"served\",\n  \"result\": {\n    \"count\": 1,\n    \"targets\": [\"facets/company/activities/20251206.jsonl#meeting_170500_720\"],\n    \"digest\": \"c7bf8b30dd52e4aff8c96a4be2868642c53d44c77a83c0f2153ac8c31348a016\"\n  }\n}"
      },
      {
        slug: "agent-memory",
        path: "chronicle/20251206/agent-memory-56ef3f88.../211600_1/note.txt",
        ghUrl: WJ + "chronicle/20251206/agent-memory-56ef3f88340b15c97d4805cf0fe3d44d4ebb3afe6502e3b00d5c732ca7c484e6/211600_1/note.txt",
        kind: "original",
        rebuildKind: "immutable",
        size: "168 B",
        role: "agent-owned memory silo, separated from William's chronicle",
        preview: "For the 6 December account, keep the twelve pound thirteen box and the forty-shilling share as two figures. Heminges expressly refused to derive the share from the box."
      },
      {
        slug: "activities",
        path: "facets/company/activities/20251206.jsonl",
        ghUrl: WJ + "facets/company/activities/20251206.jsonl",
        kind: "derived",
        rebuildKind: "model",
        size: "6.4 KB",
        role: "model-derived facet file outside chronicle/, re-derived via active thinking lane",
        preview: "{\"id\":\"meeting_170500_720\",\"facet\":\"company\",\"title\":\"Heard twelve pound thirteen and a forty-shilling share\",\"segments\":[\"170500_720\"]}\nre-derived from surviving chronicle entries using your chosen thinking lane (not byte-for-byte deterministic across models)."
      },
      {
        slug: "fts5",
        path: "indexer/journal.sqlite (local runtime index)",
        ghUrl: null,
        kind: "derived",
        rebuildKind: "deterministic",
        size: "1.4 MB",
        role: "journal-wide SQLite FTS5 BM25 index, rebuilt deterministically offline with zero LLM",
        preview: "SQLite 3 · FTS5 virtual table (bm25 ranking, unicode61 tokenizer)\n0 text vector columns · 0 external index services\ngenerated locally at runtime (not committed to git); rebuilds deterministically from surviving plain files."
      },
      {
        slug: "stats",
        path: "chronicle/20251206/stats.json",
        ghUrl: WJ + "chronicle/20251206/stats.json",
        kind: "derived",
        rebuildKind: "deterministic",
        size: "4.6 KB",
        role: "day-level memoization coverage record, recomputed from chronicle files",
        preview: "{\n  \"schema_version\": 10,\n  \"day\": \"20251206\",\n  \"stats\": { \"transcript_segments\": 50, \"percept_frames\": 9, \"day_bytes\": 736692 },\n  \"daily_coverage\": { \"units\": 7 }\n}"
      }
    ],

    /* 4 displayed units (of 7 in stats.json) for Instrument 3 */
    coverageUnits: [
      {
        name: "morning_briefing",
        facet: "day-wide",
        affectedByNote: true,
        evidenceRev: "20103c33f93671c0a4467246926542ad7d9c9b1ceb1326fe2a1b1a915782a5ad",
        evidenceRevEdited: "8f41c09b2271e40aa9b31102a74c90df3148a9c50e87b4c210f3a9d64e7b1102",
        contractDigest: "40f6ec89fd8b80947c2d431fca4955ff05f86b2beb2696d6671808af2e4f75d1",
        contractDigestBumped: "91d4a7c3882ef5119b04c2aa8013e67f55a1089be12c38f0a47b629c5d012e84"
      },
      {
        name: "entities:entities_review",
        facet: "company",
        affectedByNote: false,
        evidenceRev: "94ce019fb9a3f09af7c6a6a2c4545b7796803830900f5ad67a81b8b633d1c8d6",
        evidenceRevEdited: "94ce019fb9a3f09af7c6a6a2c4545b7796803830900f5ad67a81b8b633d1c8d6",
        contractDigest: "5c0b37a6f96ae92e744125132831473fedcaf1a2d7a273bedba679a5ef6a59bc",
        contractDigestBumped: "73a900ef14bc2948d6120c33ab941e77c0f15d98a472e110c66b09f34a2e7d19"
      },
      {
        name: "entities:entities_review",
        facet: "household",
        affectedByNote: true,
        evidenceRev: "79353b08f510c216199b068beb3fbd44bd54bbd188d2006cbb86cb17c3ece4c6",
        evidenceRevEdited: "d409e71b62a8f310cc74b921e60a339f1184c60e5b27a1d984f301cc6b9a5410",
        contractDigest: "5c0b37a6f96ae92e744125132831473fedcaf1a2d7a273bedba679a5ef6a59bc",
        contractDigestBumped: "73a900ef14bc2948d6120c33ab941e77c0f15d98a472e110c66b09f34a2e7d19"
      },
      {
        name: "entities:entity_observer",
        facet: "company",
        affectedByNote: false,
        evidenceRev: "058bae499bd295581c088db97d3a6aff3eb35559c900f85593336a5fffae22d9",
        evidenceRevEdited: "058bae499bd295581c088db97d3a6aff3eb35559c900f85593336a5fffae22d9",
        contractDigest: "73c34dad0cee4fcdd3b4dcf381bcfe26ebca80d2e474e09aac1d372f5e42b0fe",
        contractDigestBumped: "73c34dad0cee4fcdd3b4dcf381bcfe26ebca80d2e474e09aac1d372f5e42b0fe"
      }
    ],

    /* Real FireRedVAD + WeSpeaker ResNet34-256 measurements computed directly from chronicle/20251206/talk/084000_600/audio.flac */
    talk0840: {
  "segment": "chronicle/20251206/talk/084000_600",
  "rawFile": "audio.flac",
  "clipDurationSec": 42.4,
  "fullSegmentDurationSec": 187.28,
  "vadModel": "firered_vad.onnx",
  "vadDefaultThreshold": 0.2,
  "vadNegativeDelta": 0.15,
  "reduceMinGapSec": 2.0,
  "reduceGapBufferSec": 1.0,
  "speakerModel": "wespeaker-resnet34-256.onnx",
  "speakerThresholds": {
    "acousticHigh": 0.36,
    "acousticMedium": 0.22,
    "ownerThreshold": 0.43,
    "policyHighUnfamiliar": 0.70,
    "policyOwnerLeadUnfamiliar": 0.44,
    "policyGuestLeadUnfamiliar": 0.25,
    "consolidateMerge": 0.65,
    "runMatch": 0.72
  },
  "buckets": [
    {
      "t0": 0.0,
      "t1": 0.4,
      "p": 0.956,
      "pmax": 0.997,
      "rms": 0.113
    },
    {
      "t0": 0.4,
      "t1": 0.8,
      "p": 0.998,
      "pmax": 0.999,
      "rms": 0.1153
    },
    {
      "t0": 0.8,
      "t1": 1.2,
      "p": 0.998,
      "pmax": 0.999,
      "rms": 0.0308
    },
    {
      "t0": 1.2,
      "t1": 1.6,
      "p": 0.998,
      "pmax": 1.0,
      "rms": 0.0394
    },
    {
      "t0": 1.6,
      "t1": 2.0,
      "p": 0.459,
      "pmax": 0.999,
      "rms": 0.0361
    },
    {
      "t0": 2.0,
      "t1": 2.4,
      "p": 0.404,
      "pmax": 0.998,
      "rms": 0.038
    },
    {
      "t0": 2.4,
      "t1": 2.8,
      "p": 0.976,
      "pmax": 0.998,
      "rms": 0.042
    },
    {
      "t0": 2.8,
      "t1": 3.2,
      "p": 0.138,
      "pmax": 0.632,
      "rms": 0.0044
    },
    {
      "t0": 3.2,
      "t1": 3.6,
      "p": 0.521,
      "pmax": 0.999,
      "rms": 0.0644
    },
    {
      "t0": 3.6,
      "t1": 4.0,
      "p": 0.999,
      "pmax": 0.999,
      "rms": 0.0787
    },
    {
      "t0": 4.0,
      "t1": 4.4,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0657
    },
    {
      "t0": 4.4,
      "t1": 4.8,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.047
    },
    {
      "t0": 4.8,
      "t1": 5.2,
      "p": 0.998,
      "pmax": 0.999,
      "rms": 0.028
    },
    {
      "t0": 5.2,
      "t1": 5.6,
      "p": 0.99,
      "pmax": 0.999,
      "rms": 0.0284
    },
    {
      "t0": 5.6,
      "t1": 6.0,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0652
    },
    {
      "t0": 6.0,
      "t1": 6.4,
      "p": 0.998,
      "pmax": 1.0,
      "rms": 0.0811
    },
    {
      "t0": 6.4,
      "t1": 6.8,
      "p": 0.997,
      "pmax": 0.998,
      "rms": 0.0678
    },
    {
      "t0": 6.8,
      "t1": 7.2,
      "p": 0.998,
      "pmax": 0.999,
      "rms": 0.023
    },
    {
      "t0": 7.2,
      "t1": 7.6,
      "p": 0.996,
      "pmax": 0.998,
      "rms": 0.0676
    },
    {
      "t0": 7.6,
      "t1": 8.0,
      "p": 0.997,
      "pmax": 0.999,
      "rms": 0.0347
    },
    {
      "t0": 8.0,
      "t1": 8.4,
      "p": 0.998,
      "pmax": 0.999,
      "rms": 0.0296
    },
    {
      "t0": 8.4,
      "t1": 8.8,
      "p": 0.996,
      "pmax": 0.999,
      "rms": 0.0389
    },
    {
      "t0": 8.8,
      "t1": 9.2,
      "p": 0.997,
      "pmax": 0.998,
      "rms": 0.0133
    },
    {
      "t0": 9.2,
      "t1": 9.6,
      "p": 0.966,
      "pmax": 0.999,
      "rms": 0.0364
    },
    {
      "t0": 9.6,
      "t1": 10.0,
      "p": 0.887,
      "pmax": 0.998,
      "rms": 0.0328
    },
    {
      "t0": 10.0,
      "t1": 10.4,
      "p": 0.399,
      "pmax": 0.995,
      "rms": 0.0212
    },
    {
      "t0": 10.4,
      "t1": 10.8,
      "p": 0.999,
      "pmax": 0.999,
      "rms": 0.1306
    },
    {
      "t0": 10.8,
      "t1": 11.2,
      "p": 0.998,
      "pmax": 1.0,
      "rms": 0.0885
    },
    {
      "t0": 11.2,
      "t1": 11.6,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0937
    },
    {
      "t0": 11.6,
      "t1": 12.0,
      "p": 0.895,
      "pmax": 0.991,
      "rms": 0.0169
    },
    {
      "t0": 12.0,
      "t1": 12.4,
      "p": 0.996,
      "pmax": 0.998,
      "rms": 0.0338
    },
    {
      "t0": 12.4,
      "t1": 12.8,
      "p": 0.996,
      "pmax": 0.998,
      "rms": 0.0259
    },
    {
      "t0": 12.8,
      "t1": 13.2,
      "p": 0.329,
      "pmax": 0.986,
      "rms": 0.0085
    },
    {
      "t0": 13.2,
      "t1": 13.6,
      "p": 0.955,
      "pmax": 1.0,
      "rms": 0.0879
    },
    {
      "t0": 13.6,
      "t1": 14.0,
      "p": 0.997,
      "pmax": 1.0,
      "rms": 0.0504
    },
    {
      "t0": 14.0,
      "t1": 14.4,
      "p": 0.55,
      "pmax": 0.978,
      "rms": 0.008
    },
    {
      "t0": 14.4,
      "t1": 14.8,
      "p": 0.526,
      "pmax": 1.0,
      "rms": 0.0443
    },
    {
      "t0": 14.8,
      "t1": 15.2,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0804
    },
    {
      "t0": 15.2,
      "t1": 15.6,
      "p": 0.972,
      "pmax": 0.999,
      "rms": 0.0501
    },
    {
      "t0": 15.6,
      "t1": 16.0,
      "p": 0.514,
      "pmax": 1.0,
      "rms": 0.0321
    },
    {
      "t0": 16.0,
      "t1": 16.4,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0874
    },
    {
      "t0": 16.4,
      "t1": 16.8,
      "p": 1.0,
      "pmax": 1.0,
      "rms": 0.0599
    },
    {
      "t0": 16.8,
      "t1": 17.2,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0594
    },
    {
      "t0": 17.2,
      "t1": 17.6,
      "p": 0.938,
      "pmax": 0.996,
      "rms": 0.0125
    },
    {
      "t0": 17.6,
      "t1": 18.0,
      "p": 0.306,
      "pmax": 0.854,
      "rms": 0.0039
    },
    {
      "t0": 18.0,
      "t1": 18.4,
      "p": 0.905,
      "pmax": 0.999,
      "rms": 0.0939
    },
    {
      "t0": 18.4,
      "t1": 18.8,
      "p": 0.76,
      "pmax": 0.999,
      "rms": 0.0824
    },
    {
      "t0": 18.8,
      "t1": 19.2,
      "p": 0.999,
      "pmax": 0.999,
      "rms": 0.056
    },
    {
      "t0": 19.2,
      "t1": 19.6,
      "p": 0.997,
      "pmax": 0.999,
      "rms": 0.0279
    },
    {
      "t0": 19.6,
      "t1": 20.0,
      "p": 0.22,
      "pmax": 0.965,
      "rms": 0.0051
    },
    {
      "t0": 20.0,
      "t1": 20.4,
      "p": 0.921,
      "pmax": 1.0,
      "rms": 0.0665
    },
    {
      "t0": 20.4,
      "t1": 20.8,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0937
    },
    {
      "t0": 20.8,
      "t1": 21.2,
      "p": 1.0,
      "pmax": 1.0,
      "rms": 0.0849
    },
    {
      "t0": 21.2,
      "t1": 21.6,
      "p": 0.997,
      "pmax": 1.0,
      "rms": 0.0415
    },
    {
      "t0": 21.6,
      "t1": 22.0,
      "p": 0.955,
      "pmax": 0.999,
      "rms": 0.0362
    },
    {
      "t0": 22.0,
      "t1": 22.4,
      "p": 0.992,
      "pmax": 0.999,
      "rms": 0.0298
    },
    {
      "t0": 22.4,
      "t1": 22.8,
      "p": 1.0,
      "pmax": 1.0,
      "rms": 0.064
    },
    {
      "t0": 22.8,
      "t1": 23.2,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.042
    },
    {
      "t0": 23.2,
      "t1": 23.6,
      "p": 0.997,
      "pmax": 1.0,
      "rms": 0.0233
    },
    {
      "t0": 23.6,
      "t1": 24.0,
      "p": 0.998,
      "pmax": 1.0,
      "rms": 0.0234
    },
    {
      "t0": 24.0,
      "t1": 24.4,
      "p": 0.117,
      "pmax": 0.922,
      "rms": 0.0043
    },
    {
      "t0": 24.4,
      "t1": 24.8,
      "p": 0.754,
      "pmax": 0.999,
      "rms": 0.11
    },
    {
      "t0": 24.8,
      "t1": 25.2,
      "p": 0.998,
      "pmax": 1.0,
      "rms": 0.0292
    },
    {
      "t0": 25.2,
      "t1": 25.6,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.038
    },
    {
      "t0": 25.6,
      "t1": 26.0,
      "p": 0.996,
      "pmax": 0.999,
      "rms": 0.0357
    },
    {
      "t0": 26.0,
      "t1": 26.4,
      "p": 0.996,
      "pmax": 0.999,
      "rms": 0.0463
    },
    {
      "t0": 26.4,
      "t1": 26.8,
      "p": 0.999,
      "pmax": 0.999,
      "rms": 0.0768
    },
    {
      "t0": 26.8,
      "t1": 27.2,
      "p": 0.995,
      "pmax": 0.999,
      "rms": 0.0263
    },
    {
      "t0": 27.2,
      "t1": 27.6,
      "p": 0.991,
      "pmax": 0.999,
      "rms": 0.0361
    },
    {
      "t0": 27.6,
      "t1": 28.0,
      "p": 0.552,
      "pmax": 0.996,
      "rms": 0.0097
    },
    {
      "t0": 28.0,
      "t1": 28.4,
      "p": 0.812,
      "pmax": 0.999,
      "rms": 0.1192
    },
    {
      "t0": 28.4,
      "t1": 28.8,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0509
    },
    {
      "t0": 28.8,
      "t1": 29.2,
      "p": 0.381,
      "pmax": 1.0,
      "rms": 0.0323
    },
    {
      "t0": 29.2,
      "t1": 29.6,
      "p": 0.792,
      "pmax": 1.0,
      "rms": 0.0625
    },
    {
      "t0": 29.6,
      "t1": 30.0,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0739
    },
    {
      "t0": 30.0,
      "t1": 30.4,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0391
    },
    {
      "t0": 30.4,
      "t1": 30.8,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0286
    },
    {
      "t0": 30.8,
      "t1": 31.2,
      "p": 0.553,
      "pmax": 0.999,
      "rms": 0.0158
    },
    {
      "t0": 31.2,
      "t1": 31.6,
      "p": 0.535,
      "pmax": 0.999,
      "rms": 0.0876
    },
    {
      "t0": 31.6,
      "t1": 32.0,
      "p": 0.997,
      "pmax": 0.999,
      "rms": 0.0621
    },
    {
      "t0": 32.0,
      "t1": 32.4,
      "p": 0.999,
      "pmax": 0.999,
      "rms": 0.0531
    },
    {
      "t0": 32.4,
      "t1": 32.8,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0292
    },
    {
      "t0": 32.8,
      "t1": 33.2,
      "p": 0.813,
      "pmax": 0.999,
      "rms": 0.0294
    },
    {
      "t0": 33.2,
      "t1": 33.6,
      "p": 0.986,
      "pmax": 1.0,
      "rms": 0.0603
    },
    {
      "t0": 33.6,
      "t1": 34.0,
      "p": 0.992,
      "pmax": 0.999,
      "rms": 0.0262
    },
    {
      "t0": 34.0,
      "t1": 34.4,
      "p": 0.999,
      "pmax": 0.999,
      "rms": 0.0243
    },
    {
      "t0": 34.4,
      "t1": 34.8,
      "p": 0.431,
      "pmax": 0.999,
      "rms": 0.0118
    },
    {
      "t0": 34.8,
      "t1": 35.2,
      "p": 0.981,
      "pmax": 0.999,
      "rms": 0.0933
    },
    {
      "t0": 35.2,
      "t1": 35.6,
      "p": 0.998,
      "pmax": 0.999,
      "rms": 0.0789
    },
    {
      "t0": 35.6,
      "t1": 36.0,
      "p": 0.998,
      "pmax": 0.999,
      "rms": 0.0499
    },
    {
      "t0": 36.0,
      "t1": 36.4,
      "p": 0.625,
      "pmax": 0.997,
      "rms": 0.027
    },
    {
      "t0": 36.4,
      "t1": 36.8,
      "p": 0.671,
      "pmax": 0.999,
      "rms": 0.068
    },
    {
      "t0": 36.8,
      "t1": 37.2,
      "p": 0.999,
      "pmax": 0.999,
      "rms": 0.0791
    },
    {
      "t0": 37.2,
      "t1": 37.6,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0556
    },
    {
      "t0": 37.6,
      "t1": 38.0,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0647
    },
    {
      "t0": 38.0,
      "t1": 38.4,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0467
    },
    {
      "t0": 38.4,
      "t1": 38.8,
      "p": 0.928,
      "pmax": 1.0,
      "rms": 0.0222
    },
    {
      "t0": 38.8,
      "t1": 39.2,
      "p": 0.317,
      "pmax": 0.998,
      "rms": 0.0185
    },
    {
      "t0": 39.2,
      "t1": 39.6,
      "p": 0.998,
      "pmax": 0.999,
      "rms": 0.0634
    },
    {
      "t0": 39.6,
      "t1": 40.0,
      "p": 1.0,
      "pmax": 1.0,
      "rms": 0.056
    },
    {
      "t0": 40.0,
      "t1": 40.4,
      "p": 0.875,
      "pmax": 1.0,
      "rms": 0.0451
    },
    {
      "t0": 40.4,
      "t1": 40.8,
      "p": 0.977,
      "pmax": 0.999,
      "rms": 0.0427
    },
    {
      "t0": 40.8,
      "t1": 41.2,
      "p": 0.999,
      "pmax": 1.0,
      "rms": 0.0609
    },
    {
      "t0": 41.2,
      "t1": 41.6,
      "p": 0.999,
      "pmax": 0.999,
      "rms": 0.0348
    },
    {
      "t0": 41.6,
      "t1": 42.0,
      "p": 0.997,
      "pmax": 1.0,
      "rms": 0.0571
    },
    {
      "t0": 42.0,
      "t1": 42.38,
      "p": 0.31,
      "pmax": 0.982,
      "rms": 0.0083
    }
  ],
  "turns": [
    {
      "id": 1,
      "speaker": "dorcas_ansell",
      "displayName": "Mistress Dorcas Ansell",
      "start": 0.0,
      "end": 10.32,
      "clock": "08:40:00",
      "text": "I am going, Master Shakespeare. Church hat. I have never been inside a playhouse, and I will not have that said of me for a second winter if the thing is to be played at two.",
      "centroidScores": {
        "dorcas_ansell": 0.944,
        "william_shakespeare": 0.196,
        "alse_pinder": 0.101,
        "gillis_verbeke": 0.039
      }
    },
    {
      "id": 2,
      "speaker": "william_shakespeare",
      "displayName": "William Shakespeare",
      "start": 10.32,
      "end": 18.0,
      "clock": "08:40:10",
      "text": "The yard is full by one, if the cold holds. I did not ask you. I am glad of the hat, and I am not selling you a sermon about it.",
      "centroidScores": {
        "dorcas_ansell": 0.173,
        "william_shakespeare": 0.941,
        "alse_pinder": 0.157,
        "gillis_verbeke": 0.137
      }
    },
    {
      "id": 3,
      "speaker": "dorcas_ansell",
      "displayName": "Mistress Dorcas Ansell",
      "start": 18.0,
      "end": 28.08,
      "clock": "08:40:18",
      "text": "I am not buying a sermon. I am going where a woman can sit and still be a woman of this parish. Alse comes if she can keep her tongue in her head for the length of it.",
      "centroidScores": {
        "dorcas_ansell": 0.959,
        "william_shakespeare": 0.161,
        "alse_pinder": 0.146,
        "gillis_verbeke": 0.053
      }
    },
    {
      "id": 4,
      "speaker": "alse_pinder",
      "displayName": "Alse Pinder",
      "start": 28.08,
      "end": 34.8,
      "clock": "08:40:28",
      "text": "I can keep it. I will not ask a question in the street. I asked about the moon on Tuesday. I am not asking another.",
      "centroidScores": {
        "dorcas_ansell": 0.118,
        "william_shakespeare": 0.217,
        "alse_pinder": 0.947,
        "gillis_verbeke": 0.134
      }
    },
    {
      "id": 5,
      "speaker": "gillis_verbeke",
      "displayName": "Gillis Verbeke",
      "start": 34.8,
      "end": 42.4,
      "clock": "08:40:35",
      "text": "I am at the loom, Mistress. A playhouse is not a place I have a coat for, and the beam will not wait because Bishopsgate has a tragedy.",
      "centroidScores": {
        "dorcas_ansell": 0.054,
        "william_shakespeare": -0.008,
        "alse_pinder": 0.019,
        "gillis_verbeke": 0.918
      }
    }
  ],
  "turnCosineMatrix": [
    [
      1.0,
      0.207,
      0.904,
      0.092,
      0.03
    ],
    [
      0.207,
      1.0,
      0.168,
      0.151,
      0.036
    ],
    [
      0.904,
      0.168,
      1.0,
      0.135,
      0.039
    ],
    [
      0.092,
      0.151,
      0.135,
      1.0,
      0.03
    ],
    [
      0.03,
      0.036,
      0.039,
      0.03,
      1.0
    ]
  ]
},

    /* Real 5-minute 1fps William desktop screencast (2025-12-05 / desk / 193000_300),
       300 exact 64-bit dHashes matching solstone-core-describe/src/hash.rs, 22 real WebP stills,
       and verbatim solstone 2.0.94 describe + segment-talent outputs */
    screencast: {"segment":{"day":"20251205","dayIso":"2025-12-05","historicalDate":"Friday 5 December 1595 (eve of Romeo and Juliet opening)","stream":"desk","segmentId":"193000_300","startLocal":"19:30:00","endLocal":"19:35:00","tz":"Europe/London","fps":1,"durationSec":300,"frameCount":300,"resolution":"1440x900","webmBytes":1298629},"pipeline":{"solstoneVersion":"2.0.94","solstoneCommit":"a5645fa464","model":"gemini-3.8-flash","ocrHelper":"solstone-screen-ocr-helper (ONNX)","defaults":{"dhash":8,"sceneCut":25,"minStride":5,"ocrGate":true},"realCounts":{"kept":35,"normalKept":11,"sceneCut":7,"textChanged":17,"strideDropped":7,"belowThreshold":258,"enhanced":11,"categories":{"productivity":7,"calendar":4,"gaming":24}}},"acts":[{"id":1,"label":"act 1 \u00b7 Foul Papers","short":"Foul Papers","start":0,"end":54},{"id":2,"label":"act 2 \u00b7 Almanack","short":"Almanack","start":55,"end":87},{"id":3,"label":"act 3 \u00b7 Account Book","short":"Account Book","start":88,"end":127},{"id":4,"label":"act 4 \u00b7 Letters","short":"Letters","start":128,"end":177},{"id":5,"label":"act 5 \u00b7 Bookwheel","short":"Bookwheel","start":178,"end":244},{"id":6,"label":"act 6 \u00b7 The Stage & The Glass","short":"Stage & Glass","start":245,"end":299}],"hashes":["e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8f0e0e0e0f070","e8e8e0e0f0f0f070","e8e8e0e0f0f0f070","e8e8e0e0f0f0f070","e8e8e0e0f0f0f070","e8e8e0e0f0f0f070","e8e8e0e0f0f0f070","e8e8e0e0f0f0f070","e8e8e0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","e8e8f0e0f0f0f070","f0c0c0c0c4c4c4e4","f0c0c0c0c0c0c4ec","f0c0c0c0c0c0c0c4","f0c0c0c0c0c0c0c4","e8e8fcfcfcfc3e3a","e8e8fcfcfcfc3e3a","e8e8fcfcfcfc3e3a","e8e8fcfcfcfc3e3a","e8e8fcfcfcfc3e3a","e8e8fcfcfcfc3e3a","e8e8fcfcfcfc3e3a","e8e8fcfcfcfc3e3a","e8e8fcfcfcfc3e3a","e8e8fcfcfcfc3e3a","e8e8f0f0f0f02030","e8e8f0f0f0f02030","e8e8f0f0f0f02030","e8e8f0f0f0f02030","e8e8f0f0f0f02030","e8e8f0f0f0f02030","e8e8f0f0f0f02030","e8e8c08080a0e020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080a0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8c08080e0c020","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3e","e8e8f8f8f8f83c3e","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","e8e8f8f8f8f83c3a","f0e0c0c0c0c0f0f8","f0e0c0c0c0c0f0f8","e8e8f8f8f8f83c3a","e8e8f0f0f0f02030","e8e8f0f0f0f02020","e8e8f0f0f0f02020","e8e8f0f0f0f03020","e8e8f0f0f0f03020","e8e8f0f0f0f03020","e8e8f0f0f0f03020","e8e8f0f0f0f03020","e8e8f0f0f0f03020","e8e8e0c08080a0a0","e8e8e0c08080a0a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8c0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0c0808080a0","e8e8e0e0808080a0","e8e8e0e0808080a0","e8e8e0a0808080a0","e8e8e0a0808080a0","e8e8e0a0808080a0","e8e8e0a0808080a0","e8e8e0a0808080a0","e8e8e0a0808080a0","e8e8e0a0808080a0","e8e8e0a0808080a0","e8e8c0e08080e0a0","e8e8c0e08080e0a0","e8e8c0e08080e0a0","e8e8c0e08080e0e0","e8e8c0e08080e0a0","e8e8c0e08080e0a0","e8e8c0e08080e0a0","e8e8c0e08080e0a0","e8e8c0e08080e0a0","e8e8c0e08080e0a0","e8e8c0e08080e0a0","e8e8c0e08080e0a0","e8e8c0e08080e0a0","e8e8fcfcfcf83838","e8e8fcfcfcf83838","e8e8fcfcfcf83838","e8e8fcfcfcf83838","e8e8fcfcfcf83838","e8e8fcfcfcf83838","e8e8fcfcfcf83838","e8e8fcfcfcf83838","e8e8f8f8fcfa3838","e8e8f8f8fefa3838","e8e8f8f8fefa3838","e8e8f8f8fefa3838","e8e8f8f8fefa3838","e8e8f8f8fefa3838","e8e8f8f8fefa3838","e8e8fcfcfcf83838","e8e8f8faf8f83838","e8e8f8faf8f83838","e8e8f8faf8f83838","e8e8f8faf8f83838","e8e8f8faf8f83838","e8e8f8faf8f83838","e8e8fcfcf8fc3838","e8e8fcfcf8fc3838","f0d0c0c0c0c8c0d4","f0d0c0c0c0c8c0d4","f0d0c0c0c0c8c0d4","f0d0c0c0c0c8c0d4","f0d0c0c0c0c8c0d4","f0d0c0c0c0c8c0d4","f0d0c0c0c0c8c0e4","f0d0c0c0c0c8c0e4","f0d0c0c0c0c8c0e4","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c0c080808000","e8e8c0c080808000","e8e8c0c080808000","e8e8c0c080808000","e8e8c0c080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8c08080808000","e8e8cc8c8c8c8e3a","e8e8cc8c8c8c8e3a","f0ecd4dcf4f0f020","f0fcdcdcf4f0f020","f0ecdcdcf4f0f020","f0fcdcdcf4f0f020","f0fcdcdcf4f0f020","f0fcdcdcf4f0f020","f0fcdcdcf4f0f020","f0fcdcdcf4f0f020","e8e8cc8c8c8c8e3a","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262c3c","b43c2c2626262c3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","b43c2c2626262e3c","e8e8cccc8c8c8e3a","e8e8fcfcfcfc3e3a","e8e8fcfcfcfc3e3a","c8e8fcfcfcfc3e3a","c8e8e0e0f0f0f070","c8e8e0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070","c8e8f0e0f0f0f070"],"ocrPromoted":[12,17,25,30,43,63,74,79,108,113,144,149,155,160,165,186,193],"notes":{"0":"desktop opens at 19:30 on Foul Papers: Romeo and Juliet ('Two housholds both alike in dignitie')","1":"still reading pause by candle on the opening line of Romeo and Juliet","5":"still reading pause by candle on the opening line of Romeo and Juliet","10":"hover over Italick tool in Foul Papers toolbar","11":"place cursor at end of opening line on Romeo and Juliet sheet","12":"type prologue line 2: 'In faire Verona, where we lay our Scene,'","13":"type prologue line 3: 'From auncient grudge breake to new mutinie,'","14":"type prologue line 4: 'Where ciuill bloud makes ciuill hands vncleane.'","15":"read back the completed opening quatrain of the Prologue","17":"read back the completed opening quatrain of the Prologue","22":"click 'Sand it' to dry the ink on the Romeo and Juliet sheet","23":"ink status settles back to 'dry'","24":"pause before adding rehearsal reminders for tomorrow's opening","25":"type opening-night reminder: 'Tomorrow at two: walk out alone before the trumpets.'","26":"type vault cue note: 'Keep the light cue on his word light, never before.'","27":"type vault note for Nick Sorrell's Juliet voice","28":"pause reading the annotated Romeo and Juliet sheet","30":"pause reading the annotated Romeo and Juliet sheet","34":"open Foul Papers cabinet wide (maximize) to inspect sheets","35":"flip to 'The plot \u00b7 Romeo and Juliet'","36":"flip rapidly to 'Richard II' ('This royall throne of Kings...')","37":"flip rapidly to 'The Comedy of Errors' ('Do not explain the sea.')","38":"restore and slide Foul Papers to the left side of the desk","39":"open 'The plot \u00b7 Romeo and Juliet' on left-docked Foul Papers","40":"read the dress-rehearsal plot notes on left-docked Foul Papers","43":"read the dress-rehearsal plot notes on left-docked Foul Papers","48":"close doors of Foul Papers: starry Theatre of Memory revealed","49":"pause over the eight planetary gangways of the Theatre of Memory","54":"hover over the astronomical dial in top-right corner","55":"open Almanack from astronomical dial and slide it to the right side of the desk","56":"read Friday 5 December schedule ('Rehearsal, 9. Romeo.' / 'Play: Errors')","63":"select Saturday vj December in Almanack: Full moon & Romeo and Juliet opening","64":"pause reading Saturday vj December opening-night calendar entries","65":"quickly check Monday viij December (Richard rehearsal for Canon Row)","66":"quickly check Tuesday ix December (Canon Row: Richard II, whole play)","67":"return to Saturday vj December in Almanack","68":"read prognostication and schedule for Saturday 6 December","74":"add mark on Saturday vj December: 'Prologue at two; cressets down till light; trestle bier checked'","75":"add second mark: 'Heminges at the boxes; fresh rushes on the stage before two'","76":"still reading pause reviewing opening-night marks in right-docked Almanack","79":"still reading pause reviewing opening-night marks in right-docked Almanack","88":"close Almanack doors and open Account Book on the left side of the desk (major layout flip)","89":"review November and Saturday ledger lines in left-docked Account Book","98":"toggle Account Book amounts from Roman numerals to Arabic figures","99":"pause inspecting amounts in figures","100":"toggle Account Book amounts back to Roman numerals","101":"pause reviewing ledger entries before adding evening outlay","108":"add ledger row: 'Item two pound of tallow candles for the tiring-house' (viij d)","109":"add second outlay row ('cresset pitch and packthread for the Romeo rolls', vj d) and scroll to bottom","110":"still reading pause over the two new December 5 Account Book entries","113":"still reading pause over the two new December 5 Account Book entries","122":"widen Account Book across the board to inspect full table","123":"pause on wide Account Book","124":"restore Account Book size","125":"minimize Account Book back to the starry Theatre of Memory","126":"pause at the starry Theatre of Memory with 3 lit footlights","127":"pause at the starry Theatre of Memory with 3 lit footlights","134":"open Letters on the right side of the desk (Anne Shakespeare thread)","135":"read Anne Shakespeare's letters from Henley Street, Stratford","144":"scroll up in Anne's thread to re-read her July fire letter","145":"pause reading Anne's July letter","146":"glance quickly at second correspondent thread","147":"glance quickly at third correspondent thread","148":"return to Anne Shakespeare's thread","149":"pause before composing an evening reply to Anne","155":"begin composing evening letter to Anne about tomorrow's opening","156":"continue letter to Anne: 'The yard will be full and the moon is full over Bishopsgate.'","157":"continue letter: Hobbins carrier money waiting for Thursday the eighteenth","158":"finish letter to Anne ('Tell Susanna and Judith... kiss Hamnet for me. W.S.')","159":"re-read composed letter to Anne in the compose box","160":"re-read composed letter to Anne in the compose box","165":"click 'Seal and send': letter enters thread ('waits at the Bell')","166":"still reading pause on sent letter to Anne waiting at the Bell","178":"close Letters doors and open Bookwheel on the left side of the desk (Paul's stalls)","179":"browse the stalls of Paul's Churchyard on left-docked Bookwheel","186":"open 'The bills on the posts' on Bookwheel (Theatre & Rose playbills)","187":"read the Rose and Theatre playbills for the week","193":"click Back to Paul's stalls","194":"open 'The Register of the Stationers'","195":"read Stationers' Register entries (Venus and Adonis, Lucrece, Plutarch)","200":"filter Stationers' Register by 'Field'","201":"inspect filtered Richard Field entries","202":"add second Bookwheel tab on Holinshed's Chronicles (Richard II) and widen cabinet","203":"read Holinshed's Chronicle of King Richard the Second","211":"minimize Bookwheel and open Commonplace Book on the right side ('Of Kings')","212":"read Commonplace Book entries under 'Of Kings'","219":"switch Commonplace Book to 'Words' ('Romeus. Romeo is better in the mouth.')","220":"pause reading 'Words' commonplace notes","224":"flip quickly to 'Faces' (note on Nick's voice at the cue)","225":"flip to 'Of Love' heading","226":"pause before entering a new commonplace line under 'Of Love'","231":"draft new commonplace entry under 'Of Love' with provenance","232":"click 'Enter it': quotation enters Commonplace Book under 'Of Love'","233":"still reading pause over the newly entered 'Of Love' commonplace quotation","243":"restore left-docked Foul Papers beside right-docked Commonplace Book","244":"pause with two cabinets open across the desk","245":"enter The Stage overview: all six open cabinets arranged across the dark scrim","246":"pause viewing all six open cabinets on The Stage","253":"leave The Stage overview back to two-cabinet desk","254":"open The Glass wide (dark mahogany frame: John Heminges portrait)","255":"pause viewing John Heminges's portrait in The Glass","261":"select Richard Burbage in The Glass roster","262":"pause looking at Richard Burbage's portrait","263":"glance at Anne Shakespeare's portrait in The Glass","264":"glance at Will Kemp's portrait in The Glass","265":"return to Richard Burbage in The Glass","266":"still pause on Richard Burbage's tile: decides not to summon him yet","274":"put out lamp on The Glass: returns to Foul Papers & Commonplace Book","275":"close Commonplace Book (rapid teardown)","276":"close Bookwheel (rapid teardown)","277":"close remaining background cabinets: only Foul Papers remains lit","278":"slide Foul Papers back to center and open annotated 'Romeo and Juliet' prologue","279":"re-read the opening quatrain and rehearsal cues by candle","280":"quiet evening reading pause on Romeo and Juliet before closing for the night"},"keptMeta":{"0":{"fid":1,"cat":"productivity","enh":true,"desc":"The screenshot shows an ornate, retro-themed desktop interface styled like an astronomical/period system, featuring a centered text editing window titled 'FOUL PAPERS'. The document editor displays Shakespearean text with a manuscript list on the left and writing tools across the top."},"12":{"fid":13,"cat":"productivity","enh":true,"desc":"A single stylized vintage text editor window titled 'FOUL PAPERS' is centered on a dark blue starry desktop with celestial diagram elements. The document editor displays lines from Romeo and Juliet on a parchment-style background alongside a list of manuscripts."},"17":{"fid":18,"cat":"productivity","enh":true,"desc":"A parchment-styled text document editor window titled 'FOUL PAPERS' is centered on a starry celestial-themed desktop interface. The document window displays verses from Romeo and Juliet with an editing sidebar and controls."},"25":{"fid":26,"cat":"productivity","enh":true,"desc":"A stylized vintage text editor window titled 'FOUL PAPERS' is centered against a dark blue celestial desktop background. The editor features a document sidebar on the left and a manuscript writing area on the right displaying opening lines of Romeo and Juliet."},"30":{"fid":31,"cat":"productivity","enh":true,"desc":"A styled parchment-textured writing window titled 'FOUL PAPERS' sits centrally against a starry, dark blue astrological background. The window displays Shakespearean text notes alongside a sidebar listing literary drafts."},"35":{"fid":36,"cat":"productivity","enh":true,"desc":"A stylized parchment-themed text editor window titled 'FOUL PAPERS' sits centrally against a starry, dark celestial desktop background with an astrolabe-style clock in the upper right. The application displays a list of play documents on the left and handwritten-style draft notes on the right editing canvas."},"38":{"fid":39,"cat":"gaming","enh":false,"desc":"A video game interface shows an astrological or celestial dial menu across a starry dark blue background, with a parchment-styled text window titled 'Foul Papers' floating on the upper-left."},"43":{"fid":44,"cat":"productivity","enh":true,"desc":"A stylized document editor window titled 'FOUL PAPERS' is open on the left half of the screen displaying scriptwriting notes. It overlays a dark starry background featuring an astronomical or navigational wheel interface with menu icons."},"48":{"fid":49,"cat":"gaming","enh":false,"desc":"A fullscreen video game interface dominates the view, depicting a starry night sky above a semicircular celestial wheel interface with Elizabethan-themed options like 'The Stage', 'Foul Papers', and 'Almanack'. A clock and date indicator appear in the top-right corner against the dark starry backdrop."},"55":{"fid":56,"cat":"calendar","enh":true,"desc":"A stylized astronomical desktop or game dashboard is shown in deep blue with gold radial diagrams. An antique-styled window titled 'ALMANACK' sits in the upper right displaying a monthly calendar grid and agenda for December 1595."},"63":{"fid":64,"cat":"calendar","enh":true,"desc":"A styled historical almanack window showing a monthly calendar grid for December 1595 sits over an astrological circular dashboard with navigation sectors against a starry night sky backdrop."},"74":{"fid":75,"cat":"calendar","enh":true,"desc":"A historical-themed calendar window titled 'Almanack' displaying December 1595 sits over an astrological navigation wheel on a starry background. The window contains a monthly grid and daily agenda notes in Renaissance styling."},"79":{"fid":80,"cat":"calendar","enh":true,"desc":"An interactive calendar window styled as an antique almanac is positioned over an astronomical-themed desktop background featuring a celestial dial with menu sections. The window displays an agenda and month grid for December 1595 with daily notes."},"88":{"fid":89,"cat":"gaming","enh":false,"desc":"The screen features a stylized, historical desktop or game interface set against a starry night background, with an astrological wheel navigation system at the bottom. A framed window labeled 'Account Book' showing ledger entries in Elizabethan English and roman numerals is open on the left side."},"108":{"fid":109,"cat":"gaming","enh":false,"desc":"A video game interface designed with an astronomical, astrological night-sky aesthetic and wheel of activities dominates the screen. On the upper left, an open ledger window titled 'The Account Booke' displays historical bookkeeping records over the cosmic wheel interface."},"113":{"fid":114,"cat":"gaming","enh":false,"desc":"A video game UI fills the screen featuring a starry, astronomical-themed navigation wheel in the background. In the foreground, an antique-styled ledger window titled 'The Account Booke' displays historical financial records."},"122":{"fid":123,"cat":"gaming","enh":false,"desc":"A historical-themed video game interface styled as an Elizabethan desktop dominates the screen, displaying an open ledger titled 'The Account Booke' centered over a starry night background. A celestial clock in the top right tracks the date in December 1595 alongside astrological details."},"127":{"fid":128,"cat":"gaming","enh":false,"desc":"A full-screen artistic video game interface set against a starry night sky. The bottom half displays a semi-circular astrological wheel with labeled icons including Almanack, Foul Papers, and Commonplace Book."},"134":{"fid":135,"cat":"gaming","enh":false,"desc":"A video game interface features a dark starry sky background with an astrological, wheel-shaped menu system. An antique, parchment-styled 'Letters' window is open on the right side showing correspondence threads."},"144":{"fid":145,"cat":"gaming","enh":false,"desc":"A video game interface shows a starry astronomical wheel with various menu options in the background, dominated on the right by an open parchment-styled window labeled 'LETTERS'. The letter window displays a list of correspondents and historical message threads involving Anne Shakespeare."},"149":{"fid":150,"cat":"gaming","enh":false,"desc":"A full-screen video game interface featuring an astrological, dial-themed celestial menu in the background against starry night skies. In the upper right foreground, a stylized parchment-themed 'Letters' window displays correspondence with Anne Shakespeare and other historical figures."},"155":{"fid":156,"cat":"gaming","enh":false,"desc":"A video game user interface styled like an astronomical dial against a starry night sky fills the background, with an open window titled 'Letters' displaying epistolary correspondence and message composition in the foreground."},"160":{"fid":161,"cat":"gaming","enh":false,"desc":"A video game user interface displays an astronomical or celestial dial menu across a deep blue starry background. An antique-styled parchment window titled 'LETTERS' is open on the right side, showing a historical correspondence message log and a text drafting box."},"165":{"fid":166,"cat":"gaming","enh":false,"desc":"A video game UI fills the screen against a starry celestial background with an astrological wheel interface. A stylized parchment-themed window titled 'Letters' is open on the right, displaying correspondents and message options."},"178":{"fid":179,"cat":"gaming","enh":false,"desc":"A stylized video game interface displays an antique web browser window titled 'BOOKWHEEL' on the upper left over a celestial starry background. The bottom and right portions feature astrological dials and icons representing different tools such as 'Letters', 'Coffer', 'The Stage', and 'The Glass'."},"186":{"fid":187,"cat":"gaming","enh":false,"desc":"A stylized video game interface set against a starry nighttime background with an astrolabe-like radial menu. In the upper-left, a parchment-styled browser-like window displays 'The Bills on the Posts, This Weeke' theatrical listings."},"193":{"fid":194,"cat":"gaming","enh":false,"desc":"The screen features a stylized, Elizabethan-themed desktop interface set against a starry night background with an astronomical dial navigation system. On the left side, an antique-styled browser window titled 'BOOKWHEEL' displays a page listing stalls of Paul's Churchyard."},"202":{"fid":203,"cat":"gaming","enh":false,"desc":"A video game interface designed like an antique parchment web browser titled 'BOOKWHEEL' centers on the screen against a starry nighttime sky. The browser displays text from 'The Chronicles of England, Scotland, and Irelande' with tabs and astrological/temporal clocks framing the edges."},"211":{"fid":212,"cat":"gaming","enh":false,"desc":"A video game interface fills the screen featuring a celestial, starry background with an astronomical radial wheel of options and an open text window titled 'COMMONPLACE BOOK'."},"243":{"fid":244,"cat":"gaming","enh":false,"desc":"The screenshot shows a stylized video game interface set against a starry blue astrological backdrop. Two parchment-style in-game windows, 'Foul Papers' and 'Commonplace Book', sit side by side above various celestial interactive elements."},"245":{"fid":246,"cat":"gaming","enh":false,"desc":"A thematic video game desktop interface set against a starry sky background, displaying six parchment-styled windows such as Letters, Commonplace Book, Almanack, Foul Papers, Bookwheel, and Account Book arranged in two rows. Circular planetary dials, candles, and mystic iconography frame the bottom of the screen."},"253":{"fid":254,"cat":"gaming","enh":false,"desc":"A stylized vintage video game interface set against a starry night-sky background, displaying two antique-styled floating windows side by side labeled 'Foul Papers' and 'Commonplace Book'. An ornate circular navigational HUD appears along the bottom edge of the screen."},"254":{"fid":255,"cat":"gaming","enh":false,"desc":"The screenshot shows an ornate historical desktop UI from an interactive mystery game, featuring antique-styled floating windows over a starry background. The center window displays 'The Glass' showing a list of character portraits and details for John Heminges, overlapping background windows."},"274":{"fid":275,"cat":"gaming","enh":false,"desc":"The screenshot shows a stylized video game desktop interface set against a starry celestial backdrop. Two wooden-framed manuscript windows, titled 'Foul Papers' and 'Commonplace Book', sit side by side above theatrical and celestial navigation controls."},"278":{"fid":279,"cat":"gaming","enh":false,"desc":"A stylized antique desktop-style game interface against a starry dark blue background, featuring celestial diagrams and icons at the bottom. In the center, a parchment-style text editor window titled 'FOUL PAPERS Romeo and Juliet' displays theatrical notes and lines in early modern English."}},"stills":[{"idx":0,"ts":"19:30:00","t":"00:00","act":"act1_foul_papers","title":"Foul Papers \u00b7 Q2 opening line","primary":true,"src":"data:image/webp;base64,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"},{"idx":5,"ts":"19:30:05","t":"00:05","act":"act1_foul_papers","title":"candlelit reading pause","primary":true,"src":"data:image/webp;base64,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"},{"idx":12,"ts":"19:30:12","t":"00:12","act":"act1_foul_papers","title":"line 2 typed (0 bits changed)","primary":true,"src":"data:image/webp;base64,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"},{"idx":15,"ts":"19:30:15","t":"00:15","act":"act1_foul_papers","title":"quatrain reading pause","primary":false,"src":"data:image/webp;base64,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"},{"idx":17,"ts":"19:30:17","t":"00:17","act":"act1_foul_papers","title":"lines 3-4 typed (3 bits)","primary":false,"src":"data:image/webp;base64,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"},{"idx":22,"ts":"19:30:22","t":"00:22","act":"act1_foul_papers","title":"click 'Sand it' to dry ink","primary":false,"src":"data:image/webp;base64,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"},{"idx":30,"ts":"19:30:30","t":"00:30","act":"act1_foul_papers","title":"stage cues typed (0 bits)","primary":true,"src":"data:image/webp;base64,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"},{"idx":34,"ts":"19:30:34","t":"00:34","act":"act1_foul_papers","title":"maximize cabinet (< 5 s)","primary":true,"src":"data:image/webp;base64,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"},{"idx":35,"ts":"19:30:35","t":"00:35","act":"act1_foul_papers","title":"flip to 'The plot'","primary":false,"src":"data:image/webp;base64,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"},{"idx":38,"ts":"19:30:38","t":"00:38","act":"act1_foul_papers","title":"dock Foul Papers left","primary":true,"src":"data:image/webp;base64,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"},{"idx":48,"ts":"19:30:48","t":"00:48","act":"act1_foul_papers","title":"close to starry dial","primary":false,"src":"data:image/webp;base64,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"},{"idx":55,"ts":"19:30:55","t":"00:55","act":"act2_almanack","title":"open December Almanack","primary":true,"src":"data:image/webp;base64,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"},{"idx":79,"ts":"19:31:19","t":"01:19","act":"act2_almanack","title":"opening-night marks pause","primary":false,"src":"data:image/webp;base64,UklGRhghAABXRUJQVlA4IAwhAADwqwCdASrgASwBPpFGnUulo6MqIpOqoUASCWduYt2XAk4tE6jb0IHkAcUlXl9raFHmX+FvifT1/o+kX6ied688nffeiwvlH1v3v/5nwZ1bN+tm1/ad6/ALxZ6/zbfML978yfBPkC/6nhefiP+x7AHlD993909Rb+3/8DrakNW/8qK3XuvplXvLr0kj3Mo/HVfX/RMRUKe3IpPPJfc7K/jscN5TdrM6PaEA8zSUyq21UuO1vbbQ/Q35GE816LXfr5PowBj9PT9LpTNMoYxCUwX4QMFrgR61pwD3rk/B5YPNWolANccv1vI51HvDZy5sY0dJ6RVK4C6DtoLlR3VSYhl1hKGpr4Sw7lmy1Veu0PWs8GzfM8mXvkip1k3s7M0np0MQd3JHfB3B0DQLduWOS6GxSsUTFjvtG/MYTP4ethtGCXc1XPprO1JmfSI1/iTA2gLdmzCrQad50dBHog/JJNYd1aln1Du0eC4dqPBLHv6g+JLXnWiwvrqrD4+AsSV7BdyV5fkj/jtU4N09ORwE25I4WxmjTgwyCsFChcAF162BnPyleW72c6R5e264vwAq4eZzymde1jDJ8XTJXoOx195P0YoTyHRzYpGo9x+5puT9aPtMyU2mfFSWscxVAEn+jD+Z7oZno+ly9EtPv9yLOa4f1VZUAaFtW6I1d/swlZgNW81CA6i3E+N8phiqAJBYuDj0y7RRCH10uYPEHPsrwFg5I1tjv/AjVT8SPW3drIdaFJZtHhTdnSr03gh+NyPHH/skyUn+itZVoNENmHNomdUAnaI8xM0mMkrVbfslo+6/CmW77utP12kovl+YoG1sfRZ4JsIwwubjr7cIX8hNjmsV9PBpaffEAE77AVCcif8RbXbe5scipE1A46tfJ6masxUDm3ntjBL1IMvdEbJ3HIAAjR6mUQbddO6W6p88FCDkSt+SLyBLDjl1hprgabZgc6suXZs5rk1uUxKZBjZxncGLn/Qxuhz4qoAFktk36dqTv9lTp4A6eIogHeRWs6peNLLlfnPzcfyM2KKzAM5iF7BjGcYGEVNHuesJpdYABftiLF4ikdY+2FlzgczGrt2husbpZEt/tlkdhTCvKYB0amaJDD/izA9O8nlbcLyUtrjHWkKpcNbktn96Y4AYVNYLoErYoWylNaz0tRQoyHh5GCxQm0y88Z9iZjCkMv6DfgVuutfHIUMwHcUHBRK7nQuP6YR7/CsnkKLCi2lTS9xR9PsLccRRevGrXMK03JgH9lDeUGQqQEAM3mQl8BdWc6tS/biHuiZY7TbK8OVINB0EXK6AbNOQVX2bqWov6Q4XLy1daTYue1gVH2o3rFrf+V9w0F8NXzaVYQ2CU9KnUivk5wpzggO+7n0VWcAeqDEMpWGPxkJLqOxgBhgreLStGz6ZJxjX4AMHBHGsFvLJVa5JO6Gsqm4sg4m+40X/lxApWLSf1Kp1hgm8NxJsvYvqRFqivj8jyCJqHgjF9Fbo7eZPIG8HjWNMqBCYn85K4M3H7M72tmQVwqX5CVe0GY7uuT3ChENihlIpRI8kIQJymH/nplWF6mS8yeFwGWNci5Uvl8ao56n99hfKLFeqccdqwlcC0E2ggv7UkwhnfGPcBXKzqXs8BAg74OUpOkHcu633iAYgjbxvBM3iuoCN6EYrHGpXbYnGMTj+8RhazN0AFnoOWv46Dyiq2n+DpgYcIUdeRMTcksAIae66RmeIo0hPSHjnXkEHpnRShzKctEr4DdTTko6mEqILxAJe9wjSfB2v/UHtVObi086gJ8peZUHF8Dy6SfRgFsFhZFZNLnFOQjladFd+8smIwMXphXFR9VpesR+pz4bcTFErwn4AAP7zI29WoFgTNLXFkQ7Sjen8mibRzmnjKZHySqHKq+oT9qQjMnC2VISt91SH6W0x0HJwC3G7QXdyb7//tA74Hv4CLnfj2e7qd3GvFCiRrZ61Yj1twtX9uHBjocWuKr/92Gy+dNzFoU3d2rR/jzKhJS5wF0J8GIVgLF7XganGOmE96zuZ96FNtp/0EQV+FsmYBoVsafg6JAI0uClcCf/Hv2x7lKpAo1DQTHzSYtEtM/RokOH4dT2rBPM9/zPPoIVg+PS2hyP/mAtvWHs0BFTcJAR77+Qq/9+/oj91jxZklHJB6qnnAWrzao+AVSj+Wknk8bodwwQfVhKJMH+PRIozqL7/kGUg2FAdfWT0C5VfTc3q4QsTZYGAGHSqj1+brYqjswvjWJesYhLjlQ6lDkiDzcZQxDn3Bx/1LisdQCTGUfucHzthWEX4y3Ni6wz1ZGtMlKJwFyZn/AeK8UToAmPyynXDIM8/dkCS9rjmlpkTTRqgz3wZa5o8fZB3XbLMOEwVkqX6WDIoboUGogab2/uPR1BMM8CyEX5XW5fzFAz7z9ekSge+SX4fr+fHPI+svxwOBBpHmYavLAkcKdXXpve9//Hd0ZfvR71sT58X6c3tJB8xrSU+80y5KzUoKs4lko2RcscWWQO9Be6f4K+2mFnNgm0DnFZho5Z914sspCGEhO1QZYDPq+0OdQbKmVzknV73yTaTJMlhBARSUEb12ouJAtqAM9bRpbTT5UR1t/xhn6FUXQ2lbimRF01nuuzchRjluSuxvw5N24buuYjKIC6AtWH3Nt8C90HP32grrINhTvakgqmLYZxYmZ+hRHfOPANTMUQdjHpm/CV4GPFLL1PI33SNzqvPiPeVM4NudeEqfymCyoT44D8nzRJcX6OwkU6FftDHvXZvoS91RQLrYNChfoG93WaBog7s67E+pemo34ZUEdXddCXiQyCheE8yN9A8qIMX5qONX/sNejaQyRX+wX5iPifHdQt4xAz7xxBxm+hLWPZeilEUUtOOzv6rH1nL0mJn/gipO3KUS2+6F5mOY+flpWJHAyD1294rfRSbGcM0WxWBtElqwy26qzUhLuhtkDeIwbckp1pck4R9Yfaymi43GnL+3eUJ37RCd7Xrij/zkgXiLp2w8sjoyceuzrzg1+kgkNlC6e3hFhdh3kVIJk4ACFndtRWcY4ulO1hh7h3htykirl+cGUF7tQGofZZtdCm5icOLwV1k1yWG6BvtizyTPFnSmJAo5CvjimLKix3JbDq32NSIg0fSCjU3Gq3vOdiYhBJ43lDt6omFXA+7vZd65o/KsyIcr7n09qFxmEHfW2qlxtraeI1zadJHQtQbESBCOf4jl3Waw1PMmR1TPEbCbiL+PB3tZhH2b15hGftPcFY+h3lH4I6FraKBFlTrdheit8DkbcYGOMo3Qx2hkRgrOZOm6FN9sM3k0UUm90kiFf232Bc8qkHkbiRnGiRv/DlDjz9JLzt61hClX9gAvhKeIe2JpOb9q3K4rRmUIyE/87ZjKzUtgCXsNjIHOwNxVBAIOg5S2dst+vOo7BO/0rQY0Iov2iwboTkR8XZJlKAdwvdA9xVbCPRPiuCSlzsEB8XTXRpih4mOGj+SioFIGgl97lE1CBTGVib20nsYH+S13X2TmTVf87wImy1E0tumDniLm2R7XN3ASaat5tYmH4J6FEXwIYBqiEHxvpH310u9fbs4yAnKZk9E4JpYwLmjBorOY3rkAI1AXyD6ZPLye/Tk5YmTA0PXVDE1+/xEyQ55R8ye0ynDKxPpbgsSmD/gRExlU3r5jD8uwTmusEMS47Qt8O9ha/icEmp0dt4wMnySs2/NamRegV5UBJ8o/B9S4TsESDiRouCZbBYCstkS/VySMpWlIa9PNM1Zj6j+aW2C9NZCw8MM3747zpAXwXEkFujeh6YsHilI/wbmD+oFGG3TSbVVdS86e5+Xk7f6D2Ajiwd6dr6obaflYEY4qWDSCIMhl9pzKFnLXQDtxqugSx7ClWqMYhO+9crmY8nbN4lR3HHeIJoj2XxKkv1szrXQlK/eMN3uEij9GKjDIvGUuIJplpmWYX9V3ZKfHtgV2hqY2XieBMtLzyGFq7zQslqs9HwgYIV4QzItQTfvcMjOwRPF6c2Ho7cTY/GlumXLus/uMbRKO1ymHnrilRSlH9lLj+HevUo4FumQYzc1ZRKcejr/2BwVg/fb0TLNb1Ct3A2hPh66zPds1g/mXRafDP85XiB/zs9qwvP7ifDGUiPwH+FiZqUhh6m0tRajKBQRzII/EPjqwpxaM95ZqTuypsqWbxi0OvOhU9FmOBPX7DoCrbfStO+GuLrckkxP0FkdtvL1Gpswh9M7NgMKCHsWNyiPCsHQ9h9+tvrLza7xq31veO7ir245Qo6SQqqLbFtCbzHuvGPwTCcRkmHiWEWjYoR1x1gW3XhFuZ10rb/eX49ZuCk8SDhVXWwAz99hq4jflvDECHoiEVj8ntUr/jkeFtjWBQGGKdGmSHnSOa1IDtOZBYPlNYaPDC7YDGLKXOO08D2bHP2XQu4PewriXOVE4JS9ifDhPoJ3mp8pul/nf9gqVk3ImU/pQWQcoWs9FW7WCocZ6oBvo6Nh7mJ5E5DL7kSlZNqnam7fApdTGJpk9//gDFSmCvSMEok1F9SaLpFsHaokPv1QGPKQWPxOuKBXCDn9b97GIggmHazcXE9A3JAWXc40SiN8VitZfgPenv2e9CWnQukPzRcI1o2ww2j7U1iCFX9nx/v50RUGruCV/evCauvsSIOy6LPmWO6Vvsit7J4jMdIdTrEtbdULz95dfeRCm7M8ZimolCgJDUt3PUhOxQXRmk5cKUyUxMC7URjBhv/wWTaoAwd/eOwaezsn6WQ8KaUiy57YzSdcSYWZeyVMhQ/SMZsOpdZqmZ4x1UBBuqP+mD3AVcToYpBQ7coKD+ZkzXHsgOM8QJsSmLq7TnBFK7CSOjYaeU3LlwHe6cSR92pCEOp8OCCTtlbSAOPvEYDhe47w5cxUDoajUFRvtHhI//5I+S+oohJQjeL6QYD91je3G8QPYFQSwtX43h3GCWZr0ZYBoru84TxINyb3xBkEpo7jPJ17InoLqOA3ySA/pmg7v0/dgpB32sI5/OY+pTnuILBu25+kT6q1PwHSUIfm0mp3nRrWa8XUe/Uqa0q/0V0j/oR3ZXtx9F5gm0xsZuRTF1E7L1bhn5uU1EwTtmo2khJRewGcASKbBIk+STzhipNpe96//jhc1YiQ4b6ntQJqpj0DrV2Drcu7QA82vfd6edVTqxThuam9WA87+ebJeGoCLBxmrLN5K7uqWQ2qtMcXCGyoTUWmC5ZQvayWTu/yIo3eoycoPe6Mjsj4xchH7zr1Z7V80MvogkIaaYenT0e1jewqmzVAh2wAaIdKfBkHMaLJbyBraTlg1r/xkV9fYvyWeGoIXOYkCvDRqi0IMvS/RFiJxfFuL5C2/RJCdqJLRdSu1NkMn+q0ttcOEhqSp87uXBwW9fbBQJSY8nioJzl3zR7cgWyKhNVllN1V5ymfiq+Z/vmWfo6WoCoMJI+R2sYM9jwxR/7m6Yt6N63PBSEpe4fxgScBwY7pFxtxiih8/RWQNWnH8HutDYWZl1bZeF4a/Pluup5lUQIGCxmqF592cPfkZAs2aniiTIkDj1We9H/AZvgRcNzuheLyWDhTf3fH6Hvpno5qmo7+FEfEiy7wPJzUljmSiHsus+qUO5AYPVRJqPK61VgPdbtpuDMLHug3tiO9xvURvewPn/xdrs8NdVPQ5VYSMNETEXq5ojK6CLBHxVMiOCoVt07l3VV4MR/go+Pw1lAkmnl7ciOKQ73BDFri7D5pQ7gG2mK/yu/ptGZLFfxl4M1jeLNExmhNiwznr6OnRTLsim1acQvlhNn5++fDRRYLzXhOQn8sRfIA6xevEfD5CkqhVfiQYl3lhsiUe9cJwbMStH55vNnf0k0r3S/W7JtLyRsN8bZjv4Jex22pQIwobTUT9YxjoFV9KSfv/YE2iMQ00ovx2vPkz3cTbKYXpaLbAbc4eAC7BhzH+dOtXO9z0biyxy07aw6m2piv1YjLW/5218dLR5KMsJ7g9iZR0CzIEj76rfzkOVP9HHNlCt4/Id37ewoRct0M2UwEZgEMOlSD5vssUTm5tqVAAjAx5YV/jMpaxJDysEzgWZldnViDKqFGoNDdyFS1UULB6zXD+18L1v0rwRBS1ZuH81r3eZT5ELZEHTA/Tha5bw0+tlVOO+UDZVce5DkedoqQ+Al4rMjJuh/+6Q+eko362DJZ10LnrJKS4ujbtfAyZc+NMHbT3DZ1v2KkW7E4lMexgITwHElWzM3vKN2t5dqmr0S+jXSGoKiemfjcjKcQiYTbh5eJtns65eunoBVmoMvL1mESuYO5dD8Ua5wcAWyKkHR+QD7VQ2uS3ShLZQTBGGSvA1XsXC/UrtM8ykno9LDOqHl6PBmfY2b+qY/n9CKkk3NcbGMpDXwkfFN3yF7N5oSITj982jSYfwo6XBwm4TpSDEzzDNzqpcJc/XAT/SgONx12djEEUiZM63KKfTd31mFK4o6V4AkOZnz5OdGc9ebdKhoJgG2kR1ENioILOwwZW0cbIU9Dm5MMiL8dUV56ZJRThaXK+7Q+9Iy4Z3N68xEztr/NgM7Tov10SkeTT6yIMxL8PlyhG/cBltrm5gf5yqlFfrRANDlTwFd/0IvyxkOfvlUEauY+KwRDSLelRSuuznl4mwTNQPKwIXkSFTpRGaeCnhEAR4+3WDz4IofTYAb6EZv9o1GQw2y5P9yGxGqD+BfUhrO01EkvpEQ3J3Lhk5CODS1pv/dMIahNYrLi9HVGL0L+iU8eeMip0Z+yVOCPbSSMO5al+UlHbFr78G7BOas7VWZ03Yyfehvt7fSymiWanXAHIrmc/v7EAEIrDTYn74q/cIitR5y0hLZEWnKy2juLPrmV5HTKsYxpDCtfsstUd4G4800b3wxmuUlHr5psH6anbT1tjz3uRkrk6kPIEWzBMzq+b5a3zQlO6S1n+oMvtTDbtSkbZLlzlMka2D2XH8ifTMJDFGL5OAqBAwTjjQzZb/TFhCx5aLSbwSRgPsNs/lkNvhYQL1frWvfS+wmqQopg/tbghR9flGGONB80LgT68U8AACVulqkN1CSAWdasdZzUTi4+mK1NNVIgSBBfeyvUAKZ0eVoaYRGnDeuE/ri3yDrTcq3rKih8AecTr3QEl0QEBKRCXGILa5NnZ9btW3EfANUbU9SAYl/rvMOXdaqEElQ7+TcQVtGejOxvdFlzHZbDWjjtJPYhrTg0EUnoJWkqFio7gXkvtghTNdwhpKC34whh2Qd6eyy5rcIqeUoTMVBl/BmWcN20vxz3QEsbWGM9kWHMVzzhDVgVm/EgwZ+M7vtwCKyStQgbyA7kQlL6EGo+j2svD3ZBD1/hsRZ7+th2obY5RnYJlBqmimdkCdfCTNQwGe1Xvx2esfKmiPgvujIsNb6fq6pI9zCOjdFwsIbnTh4RdPGEQUDbDv8dWcXCd+hLrOIYJS0a6S5428w0BuY1RIKtwZbVqK+ACjdi2H5o1iB34jcUHJ7d/gNV6HeO+rX0bEe/8HLpmkb1r4gcPwGmvG2irf26f/rIAPCnPs9S3ZRtD9yiz7i4BLuKulxuSXqD0y3c3TsJb5DQXZnHMkqjrMMpXQJGeRg/tUD9gV4r0/IsMQhfNAQ5rV+Xt+tksHXFiIi6TofxA2w7Q1iBNS4wVZp1pJn/cQ50wkJMOnqECOQO+BvoovB3bl7oK4IEkZUuP+msutsbdB2b54186b8v0Bu86hIYSiZYRV8KR3YWJ4O51FtDfQhYmqVqIB586xSnnUWRU3vVBrY/5iL5wfK1yQ+YOEUjKU6PhHGqOm+34qtEzPutoCtsP809/M5xl/a7nw5AmKxFZkzPnuOqOaGulKIZQGb0HdEEFDUC9kVRxxhsPiqIUJfqwBT7xBm6BYCNz4BzQo9D5Cck0xGR9IvZvzue4r7yhz3n2Kd0XdLEMDstRmto0VgL75/4QzGerJLGfcUfRYFkQ3byNNyMTHcvy6BSlDgTEShowf06vDPcgCt9mJHZ39mBExI36TYtVumWz4E/40KVCaDuSp1o+wTOfkX9l7oj2X4EfCIfEZweLAXWmXz3k7LMtGdJcY5X0Hcc7eGrDheGdAAFjBOgeF8o0+W7mdvDxoOfJD/BGcE8q99WAG1QwAHlECZHGOmAuD7lj0YjZEfaHXUyQTMAuEtEgN/FvA2ZdzvWlRvasUfjWXbflCXfTmu17EmL8jwsHlz8cMRjBh6ADU53IR7yq6QmY1SMSPWtbvsLABFUkcYGsBKsTbpSQZL9X+c6Y8M+H4Zmk5Q6tPvoTiIgaIGqfkpBQjDCklWVsUOcq+REgNsLDHLpA58nJZ2G1R+kUC2AgY/8HA9Fz0ZAsZ5Q7XwPGqgn/yAv8+G6kIWG9m2rCFrDWWqiYomn0fZWVRm2IoPjbMNXZhee3+o+LuNnHzJCt7EYa2fdgxdCWm8putr8qBPIjoqQJkKoFF5gcv+lxwjebMtF57/3lsGQy2u67j4odEtnvz6+7xqhUQsGzB7PEklnCEffACr34rLE2/ZQXQ4eWWNAN2qBUuxDpr9MT5FJoEEsSv1ApKwUY3wttGe8V3Qe1Eyve7nQk+FiayWXShKOQ2avCWMY16DCM0fArItn/i/SysXzRtALEcrYv4hS+Lwz3vVltfV3AF+C6UZsvtlmay7i4+d0WyVoXB8oZowt5TJnI0BJ9a54zlsoXBnVlhGRJIpJ3DIaUt01y84mp76jmAQmVjmvGZSDSZVcM0oX5NF1w9ccQtu5kKjB1l1JHoK3TNoFaVOEPrFH0TWRAPoMypR+82TQAp8RY0fR8NQ+b47M5ixT0A+kfHclhlYq3zskK1ZbM+o8F9MZ1DVICsqD9tr7Kz+eVF//P+tP4kVtiz98RuclNGWe9UR7JTb07skXdFGR6usuxyxSj+GwN8AiklXROF88nHiqhue6t8SURRrXkgjwybPmNvmPkLtVJT8va4odpbYyZIryplVwRRg1rTzZ+bk2XIqjKZMzgPk0Jmns4qELYmCdlCJtO6nylGjIsEOIzd9y4g8uR8TFiio0PvqfYUXdQuLTxVGkNH+Rb3/ueSwfDh52vITV8O+NOjTHeKHqRPRJs2ubQP5p6IqoYGMhguikZqcMJWYqjHQzQHnM1Zq6KAHh3XXZg+F1+ZM6g40hWPVX+jIPhGLSmvcwY55KgiftYHpkszOInEe0D5jZCGiAuCWfBKc9ngGoCElc/ESZy6vD09fymxGhSBstFkHyoWxuRn+6/fWpeovCvFWCz+O9+Wk7sb0ilR9uPkWL7r7YyRRLqHzKt1aHI2ItIKvLKkj/NFTfCJTrzIRiAW+auxkQPrQDXPZGTYJDZyHtDpP66v73nrL1pX4JrKafYWg857zsJuDJDy68li5tmXZlXnd2IPyz6Y4kFJy9MC7h72GGIDtaBFrRAj5FBUVMAdSSRYl1tCI2EnOPyHLvW9ILAyEpEQrYANVlE1taRfvWfWPcjZD7thJRtF95+UqIXxkuAH4ulot29kO6NenhYJ/eXZu+3R9HG2xRJDI0/1trpclDRkj8TWj+Yb/LjqHRugrfqVVqZhmhZ6e+g9JHWYeuVKV7jtPpLtzo4TLubh2DX22ukgylN4/EQhxOLFnNJRGIc4fC8sBlyniaINTs3RRHVN1iNJVNKGH4aIsrgyxRhbCI3h9c9xJ+/kKrM5yNFt7PCOkfzT7X1wO9PCGLMIw9nOzCaJ+C1fdbo8iPlPjhdRPNdoLTje3LRDmwYToR49xCk9Pvd6wYn80XUhEDRVbbDytG2xvUkU20PIlWSG9rr7772C3RCKBg9+Vopcm5oVoTzfqCCH0dqnCxzGoVZxxSaRyeR0T3ItESIWe5jDc+ue279Il1D2hdyxO81YfQaJlMz8yNpNb89vQMOkixxKPJQpDHJezfhHEfH1IMBuRAIfAHmqt3InoLs/rMmCJaAjLcGrkSGlqVM4tXl+DJwuUkpxXuZfXn5q+wGpJrL/+TW2c5J9WQNNzOagQVyId3AqgA7QLyFY+92zKrUYz723Aoszc+U0sWtWT6nDmwqO6sfiynT7ALgnYW5WSxqscGMocjUxpDAlUObkx93Bcje/+vhibGdkfkdPJq7O/7y/+8CQcfZUGGZ9HoBBMpB4Xn1/PTjeEITapLVG4jSre86VCG0VamMcC0klAc/Mey8D5RT0nILVd1PwiqumOxB3zse5/EZ+X0jjk4/aYNicuw7g8NAXdwlIBzsNoinlBEBJhZ4CrA1Eyd2OUnZnve7R5P8jFvLXBEz7v0H+GrTYiWysS2Elj9Euvr+xbdD9R0XvGS8u74omVqQxyIXvGA2v8tDnvfh/b84GXKM+BgI37at92iKliixvX01/8DAjMjh7FSU/rXXIe9itpfgQEPZl7NBM5igBbsPj3/XLMSSlIUcvtrxRCCD0i3jeSTVJx/h1Gvv61nXeV5TTRq4FemO/IVEQD4WCPs0dA0ljgPR+bxOxLXZ+gsfW6ZiiOOJ5IIedH4bi3McNQt+drrUampCuQqsncp4mODUkmqCWIvdeg8k/808Ikz8mjbGfWwzYMfOvbGreLV4U3vQLigyiYkekc5H2ApDmEHUtu+lrh7fxSc/SIRc1v7yzdG3/hzsGm/qOCjYfoBfanTIIbwBdNadQM+J0axCLpFS4vdQtWwONfwBifFuAuFJ9BISXVHRP8HY/r32oT84fa9yI+oEAF++ThhSCsB6haVSOTZcFdfaKecMvwkV61t3MHB5aSxs5lJ7RpCZBkOrXUylipUeJ0K8dHTbKquJm7JYSJVU2OxbMf7MCObTVORi4hkiD5v3GuuqiJ3Qd+tVCifnmERq4x8n1SOOph3M/BsCk53aq3dgB2iXSy/hf2MpsdyuuYXpf59+at0u9SosXaG+zZfrFLfvT7aLvj+oEwdIhF78OrXb+Ei+FKQIWVEtxde/KwfrU/37MvDLY693gTDlEn4D/CvduCZacb6cxoBH4uA1Sez3jnNaDqCC7BD1MXynn+uqXt12LqEbtY9V+YZylBHtmNj4VM8GTuAJKFnuOPZoSm0LOZWSjF45J/0aCfrv8qis01yt67qnSEvtQmW4htEZpiF+CV85hf9yuBFdkNcWFI5yF3ss0Rg3tPahaERbic3fdExVGkCTR14DgkEcVA+FhRE2xw01jgBLrgil6PcGB+bV2qSgRBImmBAeywaLVej/ke0pKUXJXA1wMPVeuxi737hYlHvda3gmyfXZjSzufcY84yTW6tWMHmZn0aDEGig9en+uXzu2qWP6e0/h/MifIYEEKJefsX1UoWQj9rTenBVF9QKyh2OODsDqU/BV5hiBzCnTMaUb3sSCdYVQGhrHjKYNFQAAAA="},{"idx":88,"ts":"19:31:28","t":"01:28","act":"act3_account_book","title":"open Account Book left","primary":true,"src":"data:image/webp;base64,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"},{"idx":113,"ts":"19:31:53","t":"01:53","act":"act3_account_book","title":"Dec 5 outlays review","primary":false,"src":"data:image/webp;base64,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"},{"idx":165,"ts":"19:32:45","t":"02:45","act":"act4_letters","title":"seal letter to Anne","primary":true,"src":"data:image/webp;base64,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"},{"idx":186,"ts":"19:33:06","t":"03:06","act":"act5_bookwheel_commonplace","title":"Bookwheel playhouse bills","primary":false,"src":"data:image/webp;base64,UklGRgQkAABXRUJQVlA4IPgjAAAwpwCdASrgASwBPpFGnUulo6MlIzQaOLASCWduZiVer01kBoIa5zqryDqXlRzlfEGqd+Zf1W9+9MH+P3hnO6ed7vynRU3xb2w8H/Yf57J++BOhSnm/se9n5X6hfsDd5dp8wX3Iy+8FvEA8sf+z4U/4P/tewF+qPWE/3/JV+1+oZ0sf3j9nAfhqUNSjjcKc/L3l1uEKUNSk5HjadZA7IdPmPKnfdNSRIkcf2/wcPmjBLO2SWjkAV1DL5rEqCHIuPWwNUsvRpjKQK3GXb+34tw5li0rIXxBv7bpgNR+DD28BtwWafJwIua5w3zSCYgbGKt8ZkRYIx75fa6Gm47R5wCTf+U/FH+y6cLyUhdOTAHyDVqwIxDTFjwBeeVF6OJhZe3p7UoYjg+3WUxjKuijrfp12S+gZYoYf3GNP93ks/J6JSRql4TZ6J2vQ7OjYQIua2Qgbei5jGvgMP+iToS3nBSO4zY7oDB2sQhXWgw2ofveI+H/HTHImIdvK4vBybJJ6CGFgtcNvt5cnkrhQnDtK7GOuX4KF84Chq9x6rOnnWgXQTem5u/gbnPfB009eL782vfn5EPy2a9xzUVMP7VwcbfOCndAkO+JPeehcnsEOO+F/yW2hsfgggIOQJW1SYuzjVWHqObfjqY7roMQoHyeaOOJ13iZfMltYWGHLK26W6VnJqZb7dX79qOa6ZWygUUqy3Y874gYV9d9svdkY0q180KcE2MgR7R8wmvRKRIpRfBPMQuKh0ymgMgClsJjLVZGp0TdACZ+lEFZjy9NW5P6N1DuemCK6CKFX1zcxubKNANbOwDxTjO7+bEazp4PHCS4hPSlQR/nmv3o8pEQ+5dlbqKu/kFQ8A7zSYBxHK1e+cc6hO94lOhVprcVVdjjJjbjsNyADK9UlEkXqZKL69MweLF1Pb1lzYFwldFVb5jWE+2q1MAisZ71HjlUaTunQsZa26DwGr5r1/HK30ptEzuAGmnWptfcrRACAnpQv0okHztF4cAO9kcf5beo1IaY9/+D/u7YZPJt2vX2/qmBxBr4nDalxEXYR8YnEmq0EqXXfmS6yXzpVJmHU6nkMQPvVc69QauROCFoEskT/t+p+1GCFqa3a6SemHzoIAlt3IqSwyAraUvhdmAQ4TylVlF/53+REuzmef6vJpG4R7W03ruCeRwMzz6SAcJJgz29icQF0I/NO/dzGY5gEHY94gHNKZRge3hhLMhWCExLmt5G1lSE4NccbwzelwvhSv+TbXpoi5V93iVJ+cNuqD4CFJxfUn38yr8QBCCPp3DNHxArtd5VxMXtZfwwOtTxRpWzkQu1GsbNuz5fwuWuixVjkj/v3DxS3grvq0BqjKtnLTU3h2RKNsFROZMkD0QIBXOohULLu6fkO0JgUnclqiZV6s1ltVRQY+sOqar1SDOZfAchoaw+MKsASCMo9U5phUkyqNfRPky0OfeZWsluG7c+gZM7vQxv1Glycg9i2bRvhVAw3rf4paeXGzX4CVre5IDRRUUKyWy4ZHMz3b/wEGZBjUZZn13NMi+CDyuovPZtN+m48kC1P505Bx81P0f00bIAheuVsLDWWJWwwYgs/JRpOA32QuFtiM2JR0Orv0E6LzOnv8NOvCWXVw62HmyZ7e12pIUNIqK6J0yzIMNsdrv/o24MLeQ+QkByq6I6994jPBYwJPU2bAV+S5E4a+5Vaakmo7Q4eLrW/9OQ42M8F0DZTKnHgbwui/KQeWifgRPBlG7vPQqhghIkxxJEj9dhAsoz/Jl8ncdvoBitGUjluz0dvCPwV5BNUzBwVAAD++mheqyadP8ql7lIpmmxy0m+p/IBbm9JnLCVqkJRxzaUF0Xk6iMa8me/7B8+w0aPvQjRpEhiV6vHPb4SW4pCQhrH0aMXgjeOMa2QKlvpbeXGEhkwj8MCjM6jYwvrRDQw9QCA2dzc9D1r0PG3VzcRt7IlSx24t1aMgqC0dkgB1CVcn0f5bG8W9qtSd9XKG0k56cqRWzKTu35SfAoIKKdV4YksPtIYnCF5LkTXB1AWTSTE5VuXC028uE1/nYxyi8Bgv54IQ3czRNwMMoNI8DaHyl+n8v872mFcEm9ZP1b2HkKjWHjdzZjjCvWeNC+zf9aaPt4JPyZs8zHt/Z9kzw4M8xo7TAPkXxWOhR/OGH5m+dah8Z60Oe949NIujGiGT8a9tlmItkgcvVASjhYVooRO7WzqROgEjRCnOHGS5w3EMdvLHhlJUUDuVzE1d6kCCOC8qt240Se8zdYS1U7TLgK7+2Q92DA6/QFHF3+DDPXOabKZWyHUd4uL4zBRnrcR9O9lhVw+6rVQqXoQoiv8NmqNMhnwMCZJXP8WUpUsoiZPz416P9uTLzno6lb9vphJUGUuKfCzzGcIOUcjjoMdkuE8qnEXTerOPedMPxZZHw4WJKC8uZVQ9BbdKw0enQ1EJOGTbceabc9EILLM7GDgnbLmHpXLO32oW6osV9uGX45+A2KAPJdWsKJTokJW24vOj5I5w5epxrIQv4K2rJy+3dq/0OX/uHKE1cfKQK/d5bxDd4eCV+NCkv6ASaJV63sP+V59TO+T6GAsZxVkeV1Ou8QVgtIaEH+ctCEe9ll4+2E+KgRPMdC+YsNcossR0UDXkj/cOF1Tr9Fw66yo3+ftprOw1/tiUmpfs1QoY2RO9BTfNigkb8yaeXMs9WZE2ZlOXJJqzRCKpoQ5ZX+lVemPyPuP/d9X1R5jTVQCv6kYIcYuT9z4w7WfmPZmMkdTuNMvH6P23vteTCdccS3C4dDYVk38Ecy+QwZ8+DQa7RnAwcYBlHvDPitjX+TuCZGd0sBdkNfi6LT741H5Nj7s0cWGDwdE4MoR7F0cOzlyAPpHNs9Z2hDmKrEZJGVlqYuCjHUwR7u6IL3nerFvJh/wuG1biCcEyf3j6nj+5buS+EGUlUnaRk1Dcd6aGYVavVn7fJzKUPIpzEMaV21Ght0O2tS8GCG+luxgKTMVQRrHtOhdb7qn4u5fcSNJxhESmX95SD7wycfNLRltTRMa9QoChH334BPqiAZC84bjHnBTsaWSS//j6TMEPf7Ehoyk2T4lcapWBfMwUHVmn8sfjzqvw1esjZsJgr40U0fj/yGR6Vf3LVKyNcxdmIMIuhRTVL+/Al0rYy8z7AT3nYpkmA+bNx3jmDj6l75pB4Dazh/9wMYUMZcT8HD8tT8/POuFK9MAp9O1IxNKFAbJl7TdPIWh3xSsBemQQShWplV1h78FJK/w759hTsEWWufMqwZBM5VAOyeK4fabjAtjZrTf4tsts9loccOQ85q2B6P4bsyBWZxghYCS8rRROQf5FRhxePAyPfv697XkP3/GJpmB96lc3hS1pXa5hp4s2oABGMp+s1azIGAoOfucLBeQybO0fREfNT7CewWi0uvB/UjzdiJK8bUrkc3ecKbQrEsHIhJFRWJF4YkcvogQ6gKyzpDZsbXdmrhFp2VupSSjUBceYNxm8rt5xIESf1aBtUeU5/oSPH4BCpYBfkrcvxgQKpPsO7ZICafZBJ3ohAdzb/nOvZXLutz5LVz7jbUX6MOTjKxsBtgi74hz29hABLLzCdaRF+31toRR9EXG9NP0y9nkDX5Pz6xvNcLW+9zyjZ2NTow+PVEgE2u/EmF1oCoux5HkZIDnHfdDQ4BoSp+/ImXdhtz5i56bQXIg5yOeCv5XA3NZyyZfHIymA8IFHMcAwRFEZazqHtBODh148lrKIxkFiMM284j8e0CWZJ4rQbtdIK7gucRtHO41dcgYm1GhKehaFblLegTZqGyq0n0MaxzHrXiUZbyPAwR3+1qiJF/puCe8l8QLZHagwjDpIZEuKeHS5K/CiugAFCUJ7WX93ZSCJfK0bypWe9u5Yd7Ap88gaDsgH7XWGBTGVMfP3EyjBbOxp82uv1Ets335T08jgZ8iZ9Jc6SYlNEXiMNaI884s4FJxcYpH/ZFhzXajObo5txHm3KDY0NXQHhfGCkJM9Y8R44MwbHZL/QT3waRUJlU0j8Kh/1W6Th3hv9ZFDrFVk+3yp1W6Ab14D134BbN5UkLAl/Gah/6RxYvXAcvr+cyrP880Y23GBmEJW51jqXmeFTO7cN4FGcgbVBt0x4VU4V+b5QyAevAzZ5fN7jWfxAOrJ86m25FpNA0FDEJ/VCEqNm4adHWvSBzewBSDUh5t6pubTKbEag7DhRC2RBmnHu5wTH8Yx23OkqbNzzzBDu9XzqZq53iUeDodU8rA1lSFH84C6IJSn3n4n/7Xec3gsfZLz3b3TftVbSQKkdoPuSAqNPLtYnWE+Prp9aKs3o3oCoPSa0P/KJcqy4N16EYsOLMiu0kSuhwBWyKJA3LM0bl4DDWQVS04AFfatuvakq5UEgCN2b9EhuSl0KZsP6XT2RQ53d3MtNk1XZnArhhH9+vCXJW5/K/SJNWwI2FgUkkUdS9zqh3xzrU7DfMLmxIbZDsDC4GIz9q/nrgsWbrx8zjUByWRALmBG/XxrnpSAc+tkA8A445HvC/Y5nueeNQ8I9jh7Ccn05BtfhsuZvOli3Nv9lDb2TULIF56r9oXUPz43fRslicfdkI5ydsreV9glm51xn9R9SlaqTy5EfTPhZxtNed4YPFJ4mAmO4Z0w513iwbLlv4zUjzpGX20Pox8uQTq/ZSlgx0muuF3Ty5XcbUe5WYhguozI6WS99JXkcLKM8zKft9cq4jCtb/uW5f5PUCxBdU2S50mK6EU0wKtZ8eVhICBMBnncRqkXkiVjoJ8ndhggLWHLFVWLW0b72nqTAaYSn4zCnl8iEG+B/pTxXJ2/B3PKTFDtOSt8MXqju2yJ73DJwUz/tIXnF+NrxDxN/A93H30D/CQx0vW/kwfiRnR6PzfmmjN3TH5yM3jEHqbvF0QAEYau0q1/HAsRnUy/umMjWowYF0KxkGqsb7pPgyRNli/tMPjH7DsXQrsfZb5lr/7odUFnsovthrcV4vdZhhjVWPq/fD2ACpqgMxIUkugMngUBqxbV22y2VJqYHkvudXjawqUsCDqt4R36Jw0CbUBp6I4YT3Q0gvj9iP6DT4KwGy5TTSnsTRxrz3rbwp2XR5vYJH8YsjLBQG6XGPeCqiUpDVGLHRY9ddP00mOdocqeXxONeKN956onCDR7SZYgaJPx7ZzNQ7npOmFtN1G8zexk72TT90QyLYt8VGzrxfmfoqDMwToPz2YxN4M/AYKZENp/B/psuNza5MZo7aTE8GAzWuhakO1buXM2zs9Lzu3lZkFX3cpfBzzp6T3aatWevBii4wau6aAAsvBzvo+TT87PQxoWh0bBFYtcmyqJHXacNpcE7L0TMt4/7f1lZd+xIao3xq3+WIXZMbnfBeCWduY130Qbzm4+qqcLZe5cANKk3Hi/iU4c9ZXtLD5KCRAJbcxjvfPm2jrVeQMKOjRT/+dtTddX080rSgxviwHPz7M2yfRzhv22jr5c/wiCwFWFUMnWyTCocwD43poaqM2q3sJ6aFiYxuYNR6e8MGfBTAkq6l10PJauM9yfHQ/PQkoglmG61BtSGImxfR7ScArcgZMn2hgveVa/0iDal1qVDR0KC5gCD9d0Pj4vOKKHw/TqapLscQfAmMQRg6TgqfhA9UiLFGTJPbRA5fNeBHPrcwF+8hcOFjr9RFfp0GiEeOVQdd8VvwPUlyiHkcVivuYLBjwtKNzWdRteOo+Gv5vvwq2hIThAdjPkMFo2jCwEE8GoVHkZwaYfIZjZpgB+KxdiybKbZqWL3vnmDEN0ouqJ31m/9Eg14ziKE3ZM1CfTLLJ0zHEahssE+BAnmxg4b/ZDEdpOVwhyEEybO+HVvHSRFSps+kVERZ0Mb54b5ALrnh14PXtaQHv6SUCR9DzL300WBs/t9PKiEOAw5hnVz23WUt9FhanooUmMAlDhf5LS/oSukexjUmqUhGOL4B1rtluIodjvewZ+r/uO85l4NLjJyvzb67rLanVSDoRxoXB4weZKifDTcZT0h8+bQigD8U8OB5xk+cRpPqGliA5qmJGemQCTqlW8Ip3h8hVPA85dWdn5nGZw/fy7hQpJCDG2U5eGV7GCApdEF+JmiPft8K3k371Ug1CiuveRRtzoPDuogntqlQBQXckcxKU3rSKtXOo0Zf5RzpEUmVx0nNIMy5JufUJykKKf10ri0d+dMCgTEg+v8w+YwS26Hk3gJDtWau7cCsis2pAWYnL3MsZo2a74VRbI5WtjjtQb4/22FgpQ1KdB3PZ62+sM/yPAXtTFkMsp3y6OzpmUFAiD9Gu8bCzhM4+BFkDVd02qhkr7pPD8IS0E6beMDzfvrn9fEmmB9OM9fDWBnLFvDqB5RKv7RgvkuxIERfytzBdvWW8UXm7UbeRWoKDn6dpIcvW1neHeV4VpHrMJDfIzRu5SP8yup9y9gUPUW+QAm+2u9BsYNBBpYGFYeP6IPp8OTGESSReTZguocl9/lkg/fktArz/th/09KswLTUkLoDPgXkD2hmUqjd8/g0vvH7OL/i0U5rqeG6F0xWgTXfDaNWeG+6XaLcrd49SEyaVVLBxBTs9iyxDiHcxn5KrjGkRg0dO2f4ejwUlDO5d3A4hKxHSM9O4ObTeqAsMPhxOkso6f/8UXbUybKd5tKSR6dJyn97uCfeyx/tAofYn8vH80F5p+jLzyY+iOqsiM8+NDzsoNzkg8LH6MmKiXcN8APC/F3PI55SBPnSyg8+TGzhVCi3IqF8vFvp9jxbk552nDISJqd78omdBHLdPaHyZfDTxVXbTUHsIkxwwpRn/CKpO5s1Zpwh6SJH6c3TObBGEJonmff7mVQnjuRRFoNZUWEvLYTHFWInBQL5CUquTqlWe4aa4WGP/SQ3ofB0mhBQ6i0QLnIyGqEqLw/3KTmpGlV2eUbQ/1ahB8Ie3BixeukxzuSQB0m4B0kZJZx23BaOKbEIKVbragSTH4o7A9YLwloAO/JY5e2Dq6BdxOhHMpekCQcwmhWjHT+XDnb+oQNJI+9Zvh8xCtxaQ/JBIA4Vl7avSqF7VRWyrBExGz+gqLGi68RYoV15W456CXiOz+M/p+iYPzIWk0E65kQHghOq8Ib3a4aSuo2BbsGgFCCI19VQ8bJtWEvsfZk9uFX68j7ZrX6lb4BBFkxOag883MiA3vWbakmZIC81mXJrNkdMKcTDzoMtHJEUZTmw0u87Df6MJ2n3LAGyGgBzT9KmhH+O8cDOImQAJU4wHduFIADiqEnBlV19ZQWbQRe3GsVwFznHYTC01N6QY9ZcCIfTrWvUVrobvh6sPTfFS22yt7ULgp6HUFKWixQzvB5cqjnbgTZOSLpRWSnK/dbePPkbbNxyeejlB0pkDxyJHEErlfCy4Ntt2r5Hs2PoiLV+/75zuhW6VuHkLpP9XkaTdGWZmkZCKA4vcdHfbXWzm9g4VHAC7Uis/aTY27cTgIVAHV0u7rtg0DkfrJaqcI+Lirkij7rdj0wdso0FzQyMECAajz6TfQmocrn86gJFvvt0h14FDrZ1Qxhs5dpW20J1yuQ6Fcdli0a38Vkz9LnLjKVnS1nv+nJJ3FmS5nEEmKhwnV1ZBxWxZM7Qj9YWXkwHsFeIppwkUlwkjDSeMlsQ+mQfGygAUJnx7Pewv2UEsA99XS1GnUH+f5h39+zbPUu7bwtPCtboM+iZY95YGQfpTQskNbGSkhSbwxCiIGTsvyr1JwdvB0QeJvFsLslFiKt+cKfQWzBvPYJ9N2sDFXMFHSZE8H9AUGUFUYeqmVx0nNIMy5MBJ9PcD3FFfKJXVNRmAg8nGt0Q67VqDAbwiB3R6szOhyMkqwGzZXMSQ+Atb6HzwafjMBQbsZ6aThdlU82y+nQB20bzJqnxKkS389B9fc+0kROqp7kukPubsl7S+7asdUwM3u/9nPQ7c55fvs24HWNBBG+8vVNHKvWlSGAGpeWSxIzdtCkJHzVMxhCMYoISMYBIcPbYxgge9KuGsCy9TvJ9zZvQN9slp+4i01DVPueUwT1AAXV/hZBqY5H/4B+Ltvk0nOpaC2/nWbVyWD+KiFpgAUdK6WjfQ7jFmg5TjMWc5pdGuxuMfJsAHYDF0aJSZDiTwuseIp1MoF9tLLgwTw4mtc+zg3wE7RLUENvHUIO3+We/jgpeXoZOSRxFNbtErM8IwYRVfHt10p2HzDoGGUpf9a3YchvfKJLdUqtCyAEtKLD93opan6JuXf4iGM9BxtLx5GvIbTrJfNtJp/56dInTPbpcqPGba/JEeiLCXOdMjUvq7aSSYmxXtpPRBAWD8W8ZQYCJhzV5ydm937Jg62JUtADaBayyaZgdon7CC37li8sI8CI82JdZfeWrP9Yuo+83x1tH1xSWgDUd15KmPTJuOumRRYZSGQYMEb2aUl0OgC4AlWflx3TQq8H6iVf/M9CYrwRW+TP0wZq56Ne26/prUX7lAitelQpadCnXgnhKYXAEt9GPiWRSHba+aWNRJsdEd8O7vYkx6Fpm/+zgEWH9OZNE614hmNcj8xFPn+5jYYu1N6lL5YgZO/4PU5v+TGAJ/KVmmf+pSChapdTZ6854UyKLBR7SY2Xj/zI1hxXdh4KZD7slbTcNGhyuMtsMG+i0vbQw21kHogR/Q9+cSjv/roPpJ5MKXw2bt+Pfp04UWlhX9iYhdI4PmzKiNZ0GhtocckvF83pYUlBuL4VQPtaX2cOW7KQjGbMnA1VQ51ymld4JdKfvhPJXK9ylRs+JboQCc/zJhQ092emIWxPpfpRHWlrHxdAmHTnD6Ry6TMkYF96gEV5ONIh9unOH8o5w/qAMSoFBdRJ0g4ZWKsUfLsfYPrF96bK43KlXbQBcktcqSukWL0nyFCgc53HUDRWz8JowwoqOnS+RPbbEZyMf6JfNXVhr7evmVDqpDF6A6K0EHhTcrsswzy8EcHIO5RcNgCbojmnLlzWPYLi3Mhmk7TeC9WY36yYQGrS+QeWMQU0EssL7qnWl/6eCTrCbXdam0S6NUoxsb1vHdigkkpH4NcRX8srTC/0Rubg7qdTPZ6Jci+3HVQgZU0cTQ6JNOMxo5oPNqItDU56Tqtoaunp9oeaKBD3avbLHUkbb79DYw9JBtl19KCAuCvXjSmXdNxqWROBb/Krb2Iv22T4g7UEWSwGhJlyVOWVZoLSq6eWBkCaYvsLRXVLR6fYLVs2zedOv2FJv/46ydHb1e0RD4ZrF05uyCE3qZ6KnZrm3H1r0gVhG6ZdstHl1X1oQ4nQkikj9TBzsVoXIkgE6fWsx95i4D3GdQgRcPFTX5nPQqtDBkqwhz/r8D6pKfdplao9MYGUzi04yP47RTDbORXabpKb3MAUPTYsUPNLyBhfeXXGefK2v1juoLObrmkHaXcCuwBviBvyDszeAF4kse4V9V7idmKm1dV6hLYsc2CvAaqeIMURZnOubODwWS1s+vCiL745HvJ+DXV4XEuzNz5H9ggoQQ3gRAED7l6RgtasOt1gBiznq2Gr6dHNkJ64pMwmx/1n01b5p6+re5J3h7WoGJB97zQgjI19RjvGw+oENFLku30qxAlHFPsHiGbEzcIjIawOSIQuolcuVSaDP4Esw19q3KZh4hPXw3g5DEMYy9tzu8EPcTFLsFJrzG17i/F5YwIpGocl+eBpj2wDd1ntwbgQRoCvno83reWsprC7yoaZ4ICkUxxh/OVA5RwQcWGGd+vS0FrZb4ATQkAD20ImqS+jQaYO7pOekwblBMHGRuSL00WLTmzslk/lYMkmxYTJIMeIVXNIv0+TWwmhHZpRrrCbv9eCbHblWgp4QY+DA9f4bk0atzdtVuCMpiMfFQJsEnChef1yP2woTHfiZUkdptvIaQNu78wm8XvdmEj8pWS85SyQvzNHBvPk7FnBAT78AVpptnxowDqkBeSr29f91wLC67TwzDOhD0DGK/26EbPGB9JQLawKSpHYwgXbeI2tim1g9et+M7IY1Ly+05zJC52M0Cjac+gvyG2JOE22N7jaH4LxZSgcEE986uBX2heeqrSWsY5fkTwgrMk/ZKkhSPqp6jDgMv3SUL7BNz9OORo9pN4FIU3hakj9NuVRRr3DCw3OAte7+wRxHrtX5R+7IrJBoJAXYWYqyO7WHpCVrMhH1GI/rlA+UMfWVBSBG26uO32YizJjeDCfNhacMVNeca60Py1beKN7ZFaiDgPsQzYmVZauqVPU86wK8WbEpGyxjbFVfMNw+lgwOIwltXtqvo+KfsBvVrCYCHZ4mv2PL2Cx+upbIHRUdSvbbqGMjuObuk7ilFQfwjS7SfPStDQWcYn9db/KdtAb0XDbXYhyIOoiHg3WS/8d1FH0qKS3p3nfxJS1j2QRg6T3YdedqCz7ryta2R5+39/O0dZW5QMQx5XJP6kzPB2ZvX/+xRFHdEFI/zB4FKihgI7IV/Pr3RXObU7tpGHtlLd5y1xTrMelFXMJb9aGzEbe9yEY+VicCudSczXofCRn+VutO2n5MnmqiGjJjfzOdooLgYV/5kCY7jDzyiFAbz30/Ad1ReuqFXhV+X3oZe9lCEAfmxhntlWc9AkpLmBlYpqtUW4fajYZQh7cGStX+YgAFZixNNrGBVfo3cGSPYGrbClV1gWQnSpphSDVa10OETquwcESJKUNcbggMm9EyeArdk67DvpfAFfq9/cZZQ9PaLVyitwZYlPEB1G10y5S9TzJ+oOJsSar4jBqtJB1FepEYENMK8UP+rCU2znQ96GJMZQLoh2JPZfxFEjVns3uFrJRV8I6gavehwByZ/HRAhf8F/bnq9exhHlMWS9THvQoIChu9GPA+Xhh2LdIf7g4rfrt7k2zqcYCyW58+OkB7r5NwvrU8B5BCAeuFQF4uCqiTlbbDpjDTCYogAVdfnAPaXH6b3LuAXM617AgaVKBccl2kOuVcA2hW+MCtO7dFVNSzbGzFTOpBAi1zcNUFf94VWUAYDjbLZ7KQ2B68nsi71iQPhkEsus06a2YYSve/uJW5x539DPreNuJpqTE+r5WWzkBnwaatRSzC9yeOfbK6uNNN5BAsAS8oYXMVgQpPkI0xyHcfSfCu3PzlLP/1Ch90ZhmpYSdW8fQIiwaOzJx3KO85JOihCUzZu1XsMQU61X5WUUapgs0J9OIL4PJ683fYww0cU141K00Ww6qyz2kMxv1f/qqiWnm86hiSMfen7sDL52AcQO4/5cUYaDAy5paD/bGRhnEU8iAIq5Cqx3C0Q3QcHK4IZtUKbp4YaOqyopGA8jrUUsfjNH8OnqPBzt/L0wBQ7ZKthJgQx4RAN6EbZGoMHV+de/C74HQAS7K8mrgKL9URxyWz+XHNx8HM6PL6Irf++b90GEtq2kqfUJrfwxIdCqVX4g8PjGC0m7S5SlC/BdpPLOfNH1CAyrSgWacpfnID0kGt3qbNC2i+frV2XRcC9h6aTQgFlgwxfzlJCoOcDIdJiI8vAyeQEloLFfM0lOVdSuRLiIbQXN5vlxPxLCC6n6amLyEFYWsUa9yxC6Qt9sL3ceVTeDJtOG+17J3HAhajO9zIAHnaEYvTKYUolK2ZUqmzdGiTFXig7NKNBcIxRl65B5BXjiGL+RS0BIoOstHQcbKHALOhbGuhZ2QptM3KFw4bXCXpt5cQYLQEnoHdS/tr7tvVgghgc+FS6qNGu7ZtSdjVIdpQQFmMLIMv/iexOKzTpXmVlBcEk6hWHUh9JJ9ci7uzwVfSwlEHW7FXoxIarBNBuGI6chE1WKJyJln+U/rEg5WI1konb5eapSdi9w3Y6jl/qYXzE6lo3JWbGz+EUauwu3FMCK+YCFBrYeBx9XscWqZqEvpbHDiy8lOnQl9Ulig4jxYbwzU4qudOtJ6vgP5NQIeXxxSf+ntyGQxAHkNrfBBaZgRXUYxsB1GoLQPVh4B/u683bDnEwR5Sph6HqRlmOKImq91evUGdKH1bUzsVVAzUE7UFYqrh1KpzkFfFNkuyCj3zMqczsddGlqSNeh5fvh+bNtzCvsa5yLiU0uijj+ftMcUD93OCaSD2QUYQkMcqGyQ47vC7eK/3pGxALgW5jP0Q+4Qo5/1dF+p905BpEcgjvAYN6rZ2Jrj0c2XDSmVL1HCyzrvJK4XErmE/Whn9xPf1vJP/eCuqcJu/QG7rx6sT6cL9ezq3pKZ0PaKREXOIl4A05XJ7s9CzbG43Zjmf3aKtcg23js3OO79ya4RKfCSDycaHJHMGDbiSjwegpkuxBlkr+jRMGvzwh/3Rn/seGmeCA1K9NzxoWzRtKhF7b4vgI7YAc/IUkLoGdAQM0GBmey41DAzTCRqmkDFrWQ8Lt9jJgkZdVjQ6VNAWZ+hzWUdSAAxjBBdUzCIAAA"},{"idx":202,"ts":"19:33:22","t":"03:22","act":"act5_bookwheel_commonplace","title":"Holinshed Chronicles tab","primary":true,"src":"data:image/webp;base64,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"},{"idx":245,"ts":"19:34:05","t":"04:05","act":"act6_stage_glass_close","title":"The Stage \u00b7 6 cabinets","primary":true,"src":"data:image/webp;base64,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"},{"idx":254,"ts":"19:34:14","t":"04:14","act":"act6_stage_glass_close","title":"The Glass \u00b7 John Heminges","primary":true,"src":"data:image/webp;base64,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"},{"idx":275,"ts":"19:34:35","t":"04:35","act":"act6_stage_glass_close","title":"close Commonplace (< 5 s)","primary":false,"src":"data:image/webp;base64,UklGRgYcAABXRUJQVlA4IPobAAAwigCdASrgASwBPpFGnkwlo6MiofF6KLASCWduiSr+W03jA4ea3nqnem2EnBMcCSDm85CSZHvb/Tn/it4zzuvnx7850WF8Wvg6u5f7Zyf3Xe382dQJ1f5PzCMD/BT+J5/v+t4N/4H/vewB5RPe//ePUO6Ygz0UoR8TQW2kC8CEbVFyfaNJJwlENUEhZpLCs5uoVUZKJERO24FaNi6tl+l6O5IQI7/jELWQo7QZBDH/W09St7XQuF2L+J//4fbqCr2As0xu2mKTHVjckJUaZgOmVoHn10gXEek+GwVyrL6Q7gZViaVhXbCUQgoH+gquiK8m8bAgI/ZFczZ8Sc0Z1jAQuBIpJHgnL/IRgDtUOg/cJSlBG2Dwt3hwx1RYlp0HM4CyNP9/DqmsM0VpCDPhe/0B2ydry2GoDG/mtYWM3O9ft9/poWFkLIs49ok6/f1a6f9T2FiBHGanLSSBpPjAbXjnNOP9nI+Ntxs+fQKS185xd2IXd0ZQvtR4nKem6JswkPEBVYVqo4sIwUE2aR4y1F3rR3+7uiwfGJkCbR4ylk3QFQRUJZ+6iHgq2XueIGOSLJrkI2rStfnVMFBbTgfM6AlbgHo7rMCq8nuwpRvIVp9AdPhwD14ER3QrO3dvPCQ6I5YF2Rq4/FhXHRx1vr31CUBl4YDRpZst7mY2qLqfGMzRe2vbDZycZ2L4zJGl32a70k7PyScHh2YMSL+HKtL9hiifi+fiUq9km4Zv+g5+FjzRFE2OSdJWwz4hfeS0MxP+v/Ut2EMSa6KtCwAdZXr5XvkNLC+N7j0g0knB4ToIvlTbmnLNGxTURxUwIqgaq4wykgXCvs26Eg0S1yGg32KClaDQeiQHQkFnZRb5duMe72h8Vrd8S/yRdIv+s2syD6gFEeTSHajypGD+MdgelfVZi1bLTY/8xWLjedAwtX8aLiEARMgerl+Bx5+Mou12tOEUg+1m7tPnJb+Nzr2qroNvP0JjFEJqG4N4WhT+uB1JLUFNbXkL/6VYCDAVUcE6QriQfkoKp1xAnPuPPvcR6M341L9jFDKKcePzKw6ipfdL/bAYTUPlHeFSvZPiwE9t0D9JtOCuyVoB1QUPjsk9wIpzmMOVYpJA3sjFyq4/V/Cs9zy+dCImax7PpZWL5ShqtvUk/woITY4CIH2pWQrm0UJsYeoxCRyU4TLeFHBsrt9Jxi4T5PVuw8p7jkP3tMC806pM76ENMLp3we3xvsrsOQFcboH6KnzBEL963ExWL2LOA0NeOrYQsg8h8mobFHBcBphRRiZEAwGqTv/vnbupdpaa7ED50h2t+mtHzDChINETU28YM/m2X9ByoTZrGPzRaYc3Z9CQ26BYV1j3Qlkex9SRhxwJVCpJpPy3qHAitLC4T64vSL0JZsXXYSh4ddgUj4H3FXAlDbn1uZxJ+9tRwXYOzi2ieCIXz/orufU/zTj6i0aUB0KMNeIJqWLq0hqW8l7zP+GdusT/PbTWS+pgAP76DpZ5DBNMdX+Be5ZMfxfiYX3w5U9MZbkihU2Vr1CtdqHGEz1bE7A2mN/0FXrEwiz+JBu+ldwD/6eYaCKwwInraIsFsuMgghXhLIIG/pukTzCsMnaZqNJsCyy14HI0s4H2fa98zuFY+N411Vb0hIj78UskL5KVr+AxK1oEjpBnxfNJUikgU94ZTIHMltxb6MHPiAMYdHt5h/NGT1LfSrMcrGVDgTLYdo2hcTrV/PoveRhKl2hdzkKXCQYXLcPwcmbEGqajEjTQHgXp6liqvCnXJ5L5LnsotqL8ULAwOv4Di2r1htYOnZXq67v6+/Ew+jpwVDCyFY3ETo1620z7msU7gap7kV3YTbg5L0yjqpQYaPaBDxo/BpQIPz1tqz7Ze8hYE0tBmdPxCf7CO76hHP4KnXwZtrG9JpgA5KtaH0Gu/oyizYWg8kIrKlYNsyX4JMpjSE60xAzOn2CJ3f2oTqMjLnDdZ3+FXW9c+OXXzKmt2AtnlfUH4WfcARCO9RdkJ+pxe86S69VlWRI+ccmYLDqXysoOdRCxDMybdRp0S+5fPCqnpjst9iOab3SrW+2sjrlUdZeCFMMclPj2YuyBGSXjmOOUoXiatDL0wPNMS2KW6ESALv7G07MvsQN0H1Ipgrm6miKzP+N2RtZ/zgxXlvRHrRUDDyG6gPu9kpscsX5L7egPjZc7a4fSlvM9S8BmcPQAy3nmzgeYlj9nfbClHx+zv4nWpEHT/S4AcJW/buiH3gdzhHqcvCw2vzZQit/0p9HEP4jyz8NOxD/XH/2r/BDkaeAgLFJinTjvySJ1lf4juzVaiROZuc0ScmEvQwl02G8XK8Rp7SCmYET3ESvA1+NlnGn9HCgYF6n/Et0PY6+2EIgeuQ6H16R/82bGLHr0ZdMn+JWSiVUUTIYoGBlc7rJXWiaGe+M7sM8igcadREGhylzTbuCSRkw6lyrNO5IWqtCIWr9lTeTh1aFjFRQD8/NaSPs8x57qe6w7I3HVOoKxA8E2sRDZRYaUPBv140igWaEAa2egD0aVzDzkuTlQhzDg6ig/83jrAPR9UZyhQvy3DRBJiMyW0mDacfA/G2YxkaMBTKYEJC0lvCTGemhR/Jjh3m07+FDb+99r3nmA2QzDTbZMy1AyiGe6Kg98zNrpvLcihYecrWEji8gRoTP1pFJay1Nh2njpI667SYUhnVwj3RV8Tj/+lE+TfXC0kSl0a+NMqcxlFhFI0StNENjbMjNuVxQ+uAgc5alz+TzPZRBNCASC6tj0XZnYwKlHA4ZadIgj6feXOA/qUe5ra9m4T3o/on8UmtVwJBy/gunlmkGfSXlIvEXJ28nWU2ORBF65AXa7yktwxP5E5t3htlLx6ZDhETpdV7k8bU8j8Unz/eu8nITu4qVnS+p9s/EghXoNtMj1G3olr++3F0G90xVjya+jwJwtQXI97bUf9EvseyD8h2agbxFzvx9PRD3yOijN+9kgskNFKA05T2jnLgOIHhJgTEHffwYSQPes99Sx2aEG9jx3i9paNgtFSmgzusM+oATZJ6JZ9erqlEOKPJ2/flZqGjCknf5T3sQGIgXt6pEXBrxttCWUXD2fJQpFnnlk0VznTo6kNcG5sYSTwOhsges+N4GSFo+jV2Lc26l1XHlck+qYCj/sWeKrTVonL7M5hj+h2hiA/yv8SL/6HYqCH2f346lyAq8wC4p0HRjQG9kJAz2iHNN+OxhduJ1uzmCzDaavnN7M9tvnIy7EbrIQ4ig0l3ymPBDpUJQkbtx8RrAwDjvVmXgoAoZ8r+wjgB4Pq6J7iIhHHf7czvP1cQo88m8XekbklRW31kb+jo7t9h4vfIqB/iw06GPJP9Bl+NBs5HhhdTZwQ/cIfXdqfbEUtPtzZw7N5YLEaeJNdT0HIDCtpSxnHfYdiV6nkzDk394xcO7TN9awwciSZiLzsCAIoAOhBHNGnXrKrPY/jDXOkEyk4Q1ggZmeavvcA1qAqeQcjSv9O17mJRiCeu5HyvRyJy290OPbaXjFlRV0Nic9QmCjDLYgfkdqdckZM64KHW+dwi7XUnJm1UI+BA+aGl8HSeNWtkRLjmO3RSvx4gJ6C2OC0tQ9CWAFxcRzvssW8vSVOzwn6ZYvrV21GUazq2xlj/jVPdP4DJ5K4P/gYKBekewOQ5PFVXW6fOsJIIXmXEQEA9WL7EMd5aOhj2hSR6SrNEoX7TBE2NxiTZodaZ1qCXYekn9vfhmOIg0XMUtKgmGVX46cFyOMtoKTCyAd2srzGfpXNI2o7XB2y136KpKdoG1y+ldMiX+nyVGCA/ctTYKjrNAZsFJ2DawGSeawtMo/NU7WI5DuQxtzeapKEdFSXNdEoyeGQiPL0LYAALFwyWuVfVVy7b4UzdREJKuhT/1ATGI4bCO94AZC78Kr2aQfqx0Jxza1ioijTchAckip3FQgyBrA3qV+THtUMWClXkud316ewE9X0rdj1elXCCfFaOP9b9vMtPRsqz4a0V/Srz0lkJAiaeeyRdUNweg5IxcSyBmZUMPIO1G5gRf3ARcGccCiHSt+uSFyllXvtt5th8Ps1syPpC5xoATRc2wkTg4TtceiXvx0iQqMYnt9M8rBrOOdBEhUlb/OAjlhqXa/gkswRb7c9yjIWKtNJ+eDLoxxgo7tkImH1JPN5BEDQ10FggXRr4Ep0svIel3GH3Gq7+MFKVhDGyzRvrWNcTGfnzjANTnMKKaBgX1pKvzxZoNWrOcAaQttiGvb+KPFoDARgidcyfyJlJ8VNcOwsFZH9QoByoIwRgRQvKjQcpUv41/Fy+U4PQ4JDemtDL78U1wle/QJDM+9UYvi5ZnJJbhbtNEakITzquLEvr0LMipgxCVuOJoQbI5QKU/5hr6AfgdIiusycW69DQGxgN8RX5lbuAwMfS/tWhuuOmb4XozSYjL6GzmdK7aAEn1V6SjlzNMTeYj0wNOZVni3HeRaaS7rH7lZTjm7A3re7F5b5H9iLBDstMDXnbdAAAFuCMUgrXYB6n0Fol6W0lAUBkcBxbQrj1iaVhbHiRsJu/97dTnegcAkOL4UNMd97SXytXpRRE8wXpm4KU0LL+VhzUR1ERcpmZGurJOzuLzg0oYXxWgzKTjqHX3LpOSjEUwmyJQxIEz8da7Bry/mqTBwcy73/ISjI2cC+AFO8VerkDX8lTA1ldKLtye6vjFaWSTboOQfOX6nlWS4OHb9QsRLsrAAAtyreZZzK1MetG5m5MlNPaZfoTwk8D+zhw2KTXzRfK9v2KhU1t79r22n1A249jVHpg6z+UKATvKX++fjEaXuDsIzsvg9jB60B2KvNnd9Vq9s4tyd+yX7i45yipOjjZ0Q9TSdEKR866sl5L6SvuzFOYamFAl6RoBfqdm1vlRTJv3kkUa8/OtpDmfi9RSq54tdiu58dFGAZzjAuCtTQZdaQs9QyyLgrhc6UkIgCC5VOJRXECKYyR3OKJWfqenuBBNObK27hdurZSIVRvMJeT/KonxWHu3/v4q0XV/6hSoixH1eJZEWTK8HIj8c4JDeWjXPDmykEPicfojqKcwCpBp/PsTDNXeYAr/MJTb+5q2BDtv+ZKDDMUcx0IdUibZy3+y6wK1mpfQ1Xp01oTZY8BwCrxsAAAAnWUwKFSXC6In51rfAFLt78Qfr2vu8sapcK9dpOEz3L/gNFb/L/aitV/v3AIvItzayXzVIf6iHuYwzOBwaL5YRz+KbHKkkprjjxUTHGBV7+tYayCP/jJHYoc6fUXAM9mQBxGCpWIo3UuvYJgwsf9m67KHo2MXYB/aOTJqSsB/rsk5btzID/z8h1opXrHYlShppo6KZ+yYTODl9+LgtzAGjS6mn+Pyy8fjv9x1H9c+wAAAE/tWTyTZsOSOzdELy78fTeemgBa7qegr5OBzf0kNXpDcpHRZ/ru/+O3DxHvOEphhcUz6CUbDiQvLIE8a6Kku2Tv+CGwOZ6SmWJZa/Meplgr9kmrQZuZhneqeJoe4H3+99Q20srZfO0hYsRgazEDA1xE5jzRNmrQPhOMRmePK4/DdycnxIA0QKlxmDwTA6NUJShxR8x418sGe59xqM15YLnS5BbkgTbfqlAhqFfc/8jZ5GxEWyVMzcRiXev3K83Tx2pOfAhfCAAhxACf5ddhV9HmRTIwZHv2WTHIklaZ5G/GW2VHWQD0h3rE9/YJTtt167FRkO4kLKLC1t8DObz1A0pOmnt5FUk4r3w3OJa1wQDBxygzpk9HTBIhCNzsnhUkLzszFmMdOopyj4zI6et93PJe9t7yTk8Cn/bfkNpqFaHLjPd1QHJaikkslz66Qn79ZaAAHgCppAYN9DGg86SNTE+GS+tAcrzuFp8Ilq279YSoHdpw8zHOhOM5qL3j3sLfZQnzWMkOnU96i+DlIwZbzadujN2xYg9gn49Bd8GyztipoY9Vn79riNoy+FWQVCUEuxwoSNdJKWGZ8vsFD+/54VCu9PzNbDx3ctOABddlp8manKvXO5UijssZcMoDlDcDBvAujpbi8iXW8AAK9tFSsZMZ5jlFBaG01NqX1TmNDjCQL953bFD+YDH6gTYMdtIHu4HI2W7UeJoCQ2KxuFdr+y6qfG6J+HajiSDBvlUY/9llZH5BIJAspMvyR9bWN0CM47fsg6J9N0W5QgBJJ2DMMewJmR2QYCDi+Orqf+1AghMRCKJ4oTdIT/ZYpYXZJs4OhwvqB8bufFDbFurz5UOTIHfAZcjtBf18MVep4DJqnAaMExd2UTE+YgWSaOBE4QwlwRk18lyEv07fr1Z7+HC4xH2uNz8TzFgXlk27xr0XNuSfvCzXSGUWibUs0kxqSj9DMd4suE2/hOi/8ONfGxYr+fs9i/cYkSyRa383Uz+13UbbHDPsrik0CUfSa0bUzAZMF4fLXW+hG65lDEzZcB+SNgzpmuEP/ISLYt60CQ554czFqK7JiCKmp+PCm9KZWPb6F/oPd8fCqeQLvEr5ge2DEeX7D8WtdsFhdFi3l7K/HlkHLjEyqT0JfH1W9gsBMH0wEKcpVhv8p8YU/ghyHfsqz1c/bVZx84CuquHAyAJp6tbIB3mbLCEa9T2dLHXf69sofsHdfD9Wu1138htrXwszHWf/X90X2kEIKSo8slCeOkgQhboxS0xGn2OHh8vbHP71zs63ge/IlvWJfanpyNo3z+EAeCpsK1r7lpkMsmVZMCWCI6VDe8cbgNjTUedm46iWTXZUZuIQQ8hoZ9gTMR2WbcRlK5KCc3Tj+Gm6mizwiYVvgRS93HCbV04wJRsGfHnp0CZCstSBkCxOjqi/rJDPrBYX2yJd9jJHWdwb5+rjzMuV975bLkkNfGF8D6hrXuXD0kyB+ZZABKbay06c8rQMgENPKwMKwPHvNDYUDMUV3t97wce9+WjFQ/LtVthiOuCI8DIe3IC7oBJ4NY6jQksxeih2dbj74Soh8cxqwGyZh2nbQcWN1DYANaocMV0K5Gd5xFF+TOsQLCexb8I3mLGFpMXjMaHwKGCtEJmIzoQN36sQQx8KxZKjpo6xN/3PtphACwWTyPDpSeX9msNqtL64xOmhRgKQNpO8/1jh+lBnyJYM8vxiKpLQDwJPYhQ1kH7DpzcwuMjWp9dMZQq2RFerv3cvXdC/iEbhYiBnKqHoUK1aff5iu3KCk1zGTCphG/xoas7kz4AkYr0yzvnRxGQhrTp2yoTo2qyoFfRV8U1tmta9mP03ycakXFt+67EBomCHFrrd+e4uM4+pZh1XPpBbQy7Jzh6Jf/eQzabRC55dyi2mdNAZHLAnpVdfASjI5QcQdXDVfO/tX7pVDVwqioOMU0Ir6TEOcGx9Ux1kIjAUDSG3YvqsoYbeyfDP8LPZk2PE7hArXhlZhXFQJYXft62JhlG5t1/V7NSmllzjm3I/m5FZQvPI800iCK+4xcLyVvkQMyE0iQX2Yh+sqlAmJr+bcwBoKA3L/bcpziyQaB0n1HCKg7t9Dq/ivyxQ0A3y1mZI9m2GyLLwFN7+eSPwsdLJvwuJr9qtMtosxmRriCvD2aWykXF/3ZrOsDzCXn4kaY4EWWtgOqG9AY+k1DhbQFMBj4UXizY/0LgSuIjE5e09UybjwuG+ppiukJrkgKALjsRrruU11td17Sx2DVlLPax9eVFcjGwour8/3mUhpfU6i/pFN4n+s3mi6fjvg+bFSlnHVZ+LVT0L12mRZn9HxuOhifXuRYU6MW21NHZbWs00shYbOQbb0VGeoRQG6RUQT3oJ0QEFEkF/OxCIZEX3y0DAHa/wtWNtGAIGTT3oV1gXkEeK5E4o6NoHoko+KdPxRwojdDSXR3yuAWoAEuYFQ05gEo55xYobuwkBLOHldpLfZ1DIMPk/kNWkxOx2WSoErI60LBisL0jYj6cc73PZ1cTxoROD7iBGIBlhCOMBGzIE9Wg1ADKie6Bjy1N7YjuiNeOo7pf9yODEDF2wcW3kwz9NlenkVC5cgz+uSGvLwClFCW5vMZ7xSbgTVWNcJ2uh3MCvZS8uSs7ZVjbYh/qEPgw6TsEW5ydE7627jcxQvEAFG98Rf/7xQyfZBSJ0C4/JstCWv+tRb6pdah+qU1PDfIPNl2gJUrNok6oVerfxRQ+u6iHWWgKZW9YaYi3/Y0m+yHHgC/M5CX8TVoGe9vu0RctzRB4rHtW9XWkqWzE7CiLAfYfxijrw2OWF3oSQNiSE1r0EBT8H1aMdrGSlk5lFcVVu6V2HM4K79FYhxjyyg3Vduww8yjMiM6ks7Wxgq7bPdgvYP57RyablPZBG06RL2JKUvDiKDzlZFi9g/F0gbsh/d/NZtfeSr/dvf0JeX4gGqnwyzAQ5j8nQd2cucTCeKlmFS7B/fr6IdLP6r5axcVnF1oMy9bIDjOawYvEW6En2y0Qb/nwSeuyq5maBC/8M7bCyRbpbQRrcjOPME0naaMD5S9K96UEwCW9BPju6gDc/HWCmI+DmhYQUraeInTnAJ6x0N+ToQU0LqAGUgEgtzdCcnUzElv7kd4R0d8Kh9b+0TG8br7JJcyBSWPcbfSLN6oHAThtO3yLQW5LjWKVBnncATs3ET84SeIpIzls/vVe13X9LyPhHrSo69o8pQFsBjq2m8T0rU7CWR53l4h6N/3FpY0YIfI0h9r7S5cPxYOORIrfC5xq9Z+AGnde+5HkqkUhe3g6td6phnQNQjNnqumVLj4TZgiS6T7dZmDLTIGn5z9RFesB6aaLf2junDKGcwM7FRzNgG3lskJEqwU+87yTpuUecUzYqr/ShjlBuEV1gEuJrlt2gqv1SnGUt1XeAAy9NtFQeK+iFP3uKjNt/03Q+e7cooh+RVoWUyonq5kmnStpjc+K8XDeJkK5DTnHdAFyhwgGclOeFKmITs+OZ56vLwYGQgyi6qqio/vhGddooX35w3F6oNvJsPuGvXkhUAsOTUmo74qhfIAzQzJqIRlvl0dnhOo1lLMn2pZgJOLJElMB0XdtUPzcfAnUWvYrK9jf/yZQgikwop4iX1s3r+vx2tXgNxnt5tL9GRXw9nWuHqZMqD7X3G3RTYJ4hOu7+c4aIWjPBtMRvJj0BpnZihUTg07LLI0QW9hHQiGmfiXu0AT3j4LatDBj9DUyJ+uH917TKC3p1VLJzAkETK2GT3haDZ0SIk2WnouvNDcPQqt5DufJva314FxnUIjkvZe1Fzr4L5Xy9c72SeoW67CxEfo1fyxxEKyqzlef79KcYDxMUKnjf0kDUzTKItHYPvI0TIEEdLSaG9iQYEM6l/ZkYCE572VnxXfDqt9diU/cmy2Hs2E3MFtYcjrytq3UrmGtcKZLWZweysKST93xG1+3lQl3kGMysGFVzDFbGdKRxQaThOHP7HuJ9CkfTGjliHcVCnI1nJoNREC7D3tP7+z3Sv6w7rgq4RFAJ79q638E47fHXyede3XFRH+tmjmQmqqer0nsFwYa7ECEoS06Dz4Zl4cjUU8zx39X3kySPW8YFrViiz3D+qdFQS7DtecnUcX/lEXXqsyJ9EThHZEyduIXDJQ9qZEYaHm7qtKYKmy/CZ8J8wvgmky548qTfPOpeTrHzFbKdt2ziap7L5nNojheS7+8JkSAAAA"},{"idx":278,"ts":"19:34:38","t":"04:38","act":"act6_stage_glass_close","title":"return to Romeo prologue","primary":false,"src":"data:image/webp;base64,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"}],"outputs":{"screenJsonlHeader":{"raw":"screen.webm","first_hash":"e8e8f0e0e0e0f070","last_hash":"c8e8e0e0f0f0f070","qualified_count":35,"text_changed_count":17,"_solstone_thinking":{"model":"gemini-3.8-flash"},"_solstone_processing":{"schema":"solstone.processing.v1","state":"analyzed","reason_code":"ok","handler":"describe","attempted_at":"2026-11-29T01:48:00Z","input_size":1298629}},"screenJsonlSamples":[{"frame_id":1,"timestamp":0.0,"primary":"productivity","enhanced":true,"visual_description":"The screenshot shows an ornate, retro-themed desktop interface styled like an astronomical/period system, featuring a centered text editing window titled 'FOUL PAPERS'. The document editor displays Shakespearean text with a manuscript list on the left and writing tools across the top.","content_excerpt":"# FOUL PAPERS - Romeo and Juliet\n\n## Environment / Clock\n\nFriday the v of December, 1595  \nhalf an hour past seven of the clock at evening  \nthe moone is full  \n\n## Surrounding Celestial Navigation / Menu\n\n- COMMO...\n- LETTERS (the carrier, Thursday xviij)\n- COFFER (two locks)\n- THE STAGE (FOUL)\n- THE GLASS\n- ACCOUNT BOOK (had of the house, this Saturd...)\n\n---\n\n## Foul Papers ..."},{"frame_id":13,"timestamp":12.0,"primary":"productivity","enhanced":true,"visual_description":"A single stylized vintage text editor window titled 'FOUL PAPERS' is centered on a dark blue starry desktop with celestial diagram elements. The document editor displays lines from Romeo and Juliet on a parchment-style background alongside a list of manuscripts.","content_excerpt":"# FOUL PAPERS - Romeo and Juliet\n\nFriday the v of December, 1595  \nhalf an hour past seven of the clock at evening  \nthe moone is full\n\n### ON THE BOARD\n\n- **Romeo and Juliet**  \n  today, 19:30\n- **Richard II**  \n  Thu iiij Dec\n- **The plot \u00b7 Romeo and Juliet**  \n  Wed iij Dec\n- **The Comedy of Errors**  \n  Tue ij Dec\n- **Love's Labour's Lost**  \n  Mon j Dec\n- **The tables**  \n..."},{"frame_id":18,"timestamp":17.0,"primary":"productivity","enhanced":true,"visual_description":"A parchment-styled text document editor window titled 'FOUL PAPERS' is centered on a starry celestial-themed desktop interface. The document window displays verses from Romeo and Juliet with an editing sidebar and controls.","content_excerpt":"# FOUL PAPERS - Romeo and Juliet\n\nFriday the v of December, 1595  \nhalf an hour past seven of the clock at evening  \nthe moone is full\n\n---\n\n### ON THE BOARD\n\n- **Romeo and Juliet**  \n  today, 19:30\n- **Richard II**  \n  Thu iiij Dec\n- **The plot \u00b7 Romeo and Juliet**  \n  Wed iij Dec\n- **The Comedy of Errors**  \n  Tue ij Dec\n- **Love's Labour's Lost**  \n  Mon j Dec\n- **The tables..."},{"frame_id":39,"timestamp":38.0,"primary":"gaming","enhanced":false,"visual_description":"A video game interface shows an astrological or celestial dial menu across a starry dark blue background, with a parchment-styled text window titled 'Foul Papers' floating on the upper-left."},{"frame_id":75,"timestamp":74.0,"primary":"calendar","enhanced":true,"visual_description":"A historical-themed calendar window titled 'Almanack' displaying December 1595 sits over an astrological navigation wheel on a starry background. The window contains a monthly grid and daily agenda notes in Renaissance styling.","content_excerpt":"{\n  \"app\": \"ALMANACK (the penny almanack, with his marks)\",\n  \"view\": \"month\",\n  \"range\": \"DECEMBER MDXCV\",\n  \"events\": [\n    {\n      \"title\": \"Full moon\",\n      \"start\": \"Saturday the vj of December, 1595\",\n      \"end\": null,\n      \"location\": null,\n      \"conferencing\": null,\n      \"guests\": [],\n      \"status\": null,\n      \"recurrence\": null,\n      \"calendar\": null,\n      \"de..."},{"frame_id":246,"timestamp":245.0,"primary":"gaming","enhanced":false,"visual_description":"A thematic video game desktop interface set against a starry sky background, displaying six parchment-styled windows such as Letters, Commonplace Book, Almanack, Foul Papers, Bookwheel, and Account Book arranged in two rows. Circular planetary dials, candles, and mystic iconography frame the bottom of the screen."},{"frame_id":255,"timestamp":254.0,"primary":"gaming","enhanced":false,"visual_description":"The screenshot shows an ornate historical desktop UI from an interactive mystery game, featuring antique-styled floating windows over a starry background. The center window displays 'The Glass' showing a list of character portraits and details for John Heminges, overlapping background windows."}],"screenTextMd":"text recognized from your screens. it may contain recognition errors. this says what was visible, not what you read, typed or did. masking passwords and other secrets is best effort; your redaction rules do not apply.\n\n## 00:00 \u00b7 productivity\n- IIT\n- VI\n- Q FOUL PAPERS\n- Romco and Juliet\n- ON THE BOARD\n- ITALICK\n- STRIKE\n- SPEAKER\n- BLOT\n- SAND IT\n- Friday the v of December\\, 1595\n- balf an hour past seven of the clock\n- today\\, 19\\:30\n- Two housholds both alike in dignitie\n- at evening\n- the moone is full\n- Richard II\n- Thu iij Dec\n- The plot \u00b7 Romco and Julict\n- Wed ij Dec\n- The Comedy of Errors\n- Tue ij Dec\n- Love\\'s Labour\\'s Lost\n- Mon jDec\n- The tables\n- Fri xxviij Nov\n- The Chaucer\n- Sun xxij Nov\n- COMM\n- j lines \u00b7 6 words\n- dry\n- dignitic\n- LETTERS\n- ACEOUNT BOOK\n- the carrier\\, Thursday xwiij\n- bad of the bouse\\, this Saturd\n- THE STAGE\n- COFFER\n- THE GLASS\n- two locks\n- FOUL\n\n## 00:12 \u00b7 productivity\n- In faire Verona\\, where we lay our Scene\\,\n- ij lines\\. 14 words the ink is wet\n- soene\n- bad of the bouse\\, this Satuyd\n- 00\n\n## 00:17 \u00b7 productivity\n- From auncient grudge breake to new mutinie\\,\n- Wbere ciuill bloud makes ciuill hands vncdeane\\.\n- iij lines\\- 28 words the ink is wet\n- ondeane\n- o\\-0\n\n## 00:25 \u00b7 productivity\n- Wbere ciuill bloud makes ciuill hands ondeane\\.\n- Tomorrow at two\\: walk out alone before the trumpets\\.\n- y lines \\- 37 words the ink is wet\n- trumpets\n\n## 00:30 \u00b7 productivity\n- The plot \\. Romco and Julict\n- Keep the light cue on his word light\\'\\, never before\\.\n- Hold Nick steady in the vault if the boy\\'s voice breaks\\.\n- vij lines \u00b7 58 words the ink is wet\n- breaks\n- the carvier\\, Tbursday cwij\n\n## 00:35 \u00b7 productivity\n- F OUL PA PERS Tbe plot \u00b7 Romeo and Juliet\n- Romco and Julict\n- The lovers\\. apparel this morning\\. vault\\: tiring\\-house door for a mouth\\. trestle for a bier\\. not yet walked\\.\n- balf an bour past seven of the clock\n- not yet walked\\.\n- The plot  Romco and Juliet\n- MoniDec\n- Fri xxvij Nov\n- Sun xxiij Nov\n- ij lines\\. 22 words dry\n- walked\n- \u03c3FOUL\n\n## 01:14 \u00b7 calendar\n- ALMANACK\n- the penny almanack\\, with bis marks\n- DECEMBER\n- SATURDAY THE VJ OF\n- DECEMBER\\, 1595\n- 25\n- MDXCV \\- hath xxj dayes\\. the Sunne in Capricorne from the xij\n- ock\n- Foule wcathber\n- Good to take physicke\n- ij\n- vj\n- \u2022 Full moon\n- Rehearsal\\.\n- Rehearsal\\,\n- Dress\n- Full\n- Play\\: Romco and Julict\\, the\n- 9\\.\n- rehearsal\\,\n- Romeo\\.\n- Romea\\.\n- moon\n- Theatre\\, 2 of the clock \\(I play\\)\n- vij\n- viij\n- ix\n- xj\n- xij\n- xiij\n- Rose\\: Crack Mc\n- Rehearsal\\.\\,\n- Play\\:\n- Romeo\n- Richard\n- Errors\\,\n- Prologue at two\\; cressets down till\n- Richard\\,\n- and\n- II\\, the\n- the\n- light\\; restle bier checked\n- for\n- Juliet\\, the\n- Theatre\\,\n- xv\n- xvj\n- xvij\n- xix\n- XX\n- Make a marke\\.\\.\\.\n- Court\n- At\n- stuff\\,\n- Field\\'s\\,\n- before\n- with\n- New\n- Master\n- Edith\\.\n- James\n- xxj\n- xxiij\n- xxij\n- xxv\n- xxvj\n- xxvij\n- St\n- Rent\\,\n- Hose\\,\n- Christmas\n- Thamas\\.\n- Mistress\n- baskets\\,\n- Tilt\\-boar\n- Day\\. At\n- Church\\,\n- Ansell\\, xx\n- the order\n- to\n- i\\.\\, by\n- of going\\-\n- Richmond\\.\n- Feathers\\.\n- Stephen\\.\n- StJohn\\.\n- Rehearsal\\, 9\\. Romeo\\.\n- XXX\n- Holy\n- The\n- Innocents\\.\n- Rose\\:\n- Morning\n- year\\'s\n- CQMMONPLACE BOOK\n- Wise\n- boolk\\,\n- Words\n- prayer at\n- No play\n- Man\n- clased\\.\n- the carrier\\, Thursday xvij\n- O ALMANACK\n\n## 01:19 \u00b7 calendar\n- Play\\: Romco and Juliet\\, the\n- \u2022 Rose\\: Crack Mc\n- I1\\, the\n- light\\; trestle bier checked\n- Heminges at the boxes\\; fresh\n- rushes on the stage before two\n- Xxvj\n","senseJson":{"density":"active","content_type":"gaming","activity_summary":"Navigated an Elizabethan-themed interface, drafting lines and stage notes for Romeo and Juliet in Foul Papers, consulting the Almanack calendar, and reviewing correspondence and ledger entries.","entities":[{"type":"Project","name":"Romeo and Juliet","role":"visible","source":"screen","context":"Drafted text, plot notes, and scheduled rehearsals and performances in the system.","level":"high"},{"type":"Project","name":"Richard II","role":"visible","source":"screen","context":"Listed on the board and scheduled for rehearsal and performance.","level":"low"},{"type":"Project","name":"The Comedy of Errors","role":"visible","source":"screen","context":"Listed on the board and scheduled on the almanack for performance.","level":"low"},{"type":"Project","name":"Love's Labour's Lost","role":"visible","source":"screen","context":"Listed as a manuscript on the board.","level":"low"},{"type":"Person","name":"Anne Shakespeare","role":"visible","source":"screen","context":"Appeared in correspondence threads in the Letters window.","level":"medium"},{"type":"Person","name":"John Heminges","role":"visible","source":"screen","context":"Noted for box duties in the almanack and displayed in The Glass window.","level":"medium"},{"type":"Person","name":"Mistress Ansell","role":"visible","source":"screen","context":"Referenced in the almanack for rent due on December 22.","level":"low"},{"type":"Tool","name":"Foul Papers","role":"visible","source":"screen","context":"Used to compose lines and notes for theatrical scripts.","level":"high"},{"type":"Tool","name":"Almanack","role":"visible","source":"screen","context":"Consulted for performance dates, rehearsals, and December schedule.","level":"medium"},{"type":"Tool","name":"Bookwheel","role":"visible","source":"screen","context":"Browsed historical chronicles and churchyard postings.","level":"low"}],"facets":[{"facet":"writing","activity":"Drafted opening verses and staging directions for Romeo and Juliet in Foul Papers.","level":"high"},{"facet":"company","activity":"Reviewed playhouse rehearsals, performances, and Heminges's duties in the Almanack.","level":"medium"},{"facet":"stratford","activity":"Viewed correspondence threads with Anne Shakespeare in the Letters window.","level":"low"}],"speculative_facet":null,"meeting_detected":false,"speakers":[],"recommend":{"screen_record":true,"speaker_attribution":false},"topics":["Romeo and Juliet prologue drafting","December 1595 performance schedule","the Theatre rehearsals and staging cues","Letters correspondence with Anne Shakespeare","The Account Booke ledger entries","Bookwheel reading of Chronicles"],"quotes":[],"_topic_input_kinds":["screen_text"]},"screenJson":{"narrative":"From 7:30 PM to 7:35 PM, you interacted with a stylized Elizabethan-themed desktop interface styled around an astrolabe and celestial navigation wheel set in December 1595.\n\n### 7:30 PM\nYou drafted notes and verses in the **FOUL PAPERS** document editor under *Romeo and Juliet*. Lines added included:\n- \"In faire Verona, where we lay our Scene,\"\n- \"From auncient grudge breake to new mutinie,\"\n- \"Where ciuill bloud makes ciuill hands vncleane.\"\n- \"Tomorrow at two: walk out alone before the trumpets.\"\n- \"Keep the light cue on his word 'light', never before.\"\n- \"Hold Nick steady in the vault if the boy's voice breaks.\"\n\nYou then switched to *The plot \u00b7 Romeo and Juliet* notes, reviewing stage directions regarding the lovers, apparel, tiring-house door, and bier.\n\n### 7:31 PM\nYou consulted the **ALMANACK** view for December MDXCV, reviewing the schedule including rehearsals for *Romeo*, performances at the Theatre, court rehearsals, and personal notes involving Edith, James, and Mistress Ansell, before examining **The Account Booke** ledger entries.\n\n### 7:32 PM - 7:34 PM\nYou navigated between multiple tools across the celestial wheel:\n- **LETTERS**: viewed correspondence threads and message composition involving Anne Shakespeare.\n- **BOOKWHEEL**: opened browser-styled parchment views displaying theatrical listings (\"The Bills on the Posts, This Weeke\"), bookstalls at Paul's Church-yard, and excerpts from Holinshed's *Chronicles of England, Scotland, and Irelande*.\n- **COMMONPLACE BOOK**, **The Glass** (examining character details and portraits for John Heminges), and returned to **FOUL PAPERS**.","entities":[{"type":"Person","name":"Anne Shakespeare","role":"mentioned","context":"Correspondent in the Letters module"},{"type":"Person","name":"John Heminges","role":"mentioned","context":"Listed in The Glass module and referenced in Almanack notes"},{"type":"Person","name":"Edith","role":"mentioned","context":"Referenced in an Almanack entry for court appointments"},{"type":"Person","name":"Mistress Ansell","role":"mentioned","context":"Noted in an Almanack rent reminder"},{"type":"Tool","name":"Foul Papers","role":"mentioned","context":"Text editor used for drafting plays and notes"},{"type":"Tool","name":"Almanack","role":"mentioned","context":"Calendar tool showing December 1595 events"},{"type":"Tool","name":"Bookwheel","role":"mentioned","context":"Parchment browser tool viewing historical records and theater listings"}]}}},

    /* Relationship graph nodes (owner-only view; 90-day half-life decay computed live) */
    graphNodes: [
      { id: "william", label: "William", x: 260, y: 150, center: true, facet: "owner" },
      { id: "heminges", label: "John Heminges", x: 112, y: 74, facet: "company", status: "confirmed", baseWeight: 0.96, lastSeenDaysAgo: 0, source: "chronicle/20251206/talk/170500_720/audio.jsonl", ghUrl: WJ + "chronicle/20251206/talk/170500_720/audio.jsonl", context: "sharer & boxkeeper: twelve pound thirteen, forty shillings share." },
      { id: "kemp", label: "Will Kemp", x: 408, y: 76, facet: "company", status: "confirmed", baseWeight: 0.88, lastSeenDaysAgo: 0, source: "chronicle/20251206/talk/170500_720/audio.jsonl", ghUrl: WJ + "chronicle/20251206/talk/170500_720/audio.jsonl", context: "sharer & clown: questioned the arithmetic after Romeo." },
      { id: "r_burbage", label: "Richard Burbage", x: 438, y: 162, facet: "company", status: "confirmed", baseWeight: 0.84, lastSeenDaysAgo: 0, source: "chronicle/20251206/talk/170500_720/audio.jsonl", ghUrl: WJ + "chronicle/20251206/talk/170500_720/audio.jsonl", context: "lead player: after opening, said the five words were enough." },
      { id: "anne", label: "Anne Shakespeare", x: 96, y: 214, facet: "stratford", status: "confirmed", baseWeight: 0.95, lastSeenDaysAgo: 118, source: "chronicle/20250810/obsidian/003500_720/note_transcript.md", ghUrl: WJ + "chronicle/20250810/obsidian/003500_720/note_transcript.md", context: "Stratford source dated August 10 (118 days before December 6; another orchard note appears on August 12)." },
      { id: "dorcas", label: "Dorcas Ansell", x: 204, y: 256, facet: "household", status: "confirmed", baseWeight: 0.62, lastSeenDaysAgo: 0, source: "chronicle/20251206/import.image/141500_0/image_transcript.md", ghUrl: WJ + "chronicle/20251206/import.image/141500_0/image_transcript.md", context: "lower gallery in her church hat with Alse Pinder." },
      { id: "nick", label: "Nick Sorrell", x: 358, y: 248, facet: "company", status: "confirmed", baseWeight: 0.48, lastSeenDaysAgo: 0, source: "chronicle/20251206/import.image/140000_0/original.jpg", ghUrl: WJ + "chronicle/20251206/import.image/140000_0/original.jpg", context: "backstage fastening before opening afternoon." },
      { id: "humphrey", label: "Humphrey Larkham", x: 254, y: 42, facet: "company", status: "unconfirmed offer", baseWeight: 0.36, lastSeenDaysAgo: 0, source: "chronicle/20251206/talk/170500_720/talents/possible_names.json", ghUrl: WJ + "chronicle/20251206/talk/170500_720/talents/possible_names.json", context: "unconfirmed candidate name offer heard near tiring-house door; not auto-merged." }
    ],

    /* Full real Cargo.lock package list injected at build time from solstone-journal/core/Cargo.lock */
    cargoLockRaw: "adler2@2.0.1\naead@0.6.1\naes-gcm@0.11.1\naes-siv@0.8.0\naes@0.9.3\nahash@0.8.12\naho-corasick@1.1.5\nalloc-no-stdlib@2.0.4\nalloc-stdlib@0.2.4\nallocator-api2@0.2.21\nandroid_system_properties@0.1.6\nanstream@1.0.0\nanstyle-parse@1.0.0\nanstyle-query@1.1.5\nanstyle-wincon@3.0.11\nanstyle@1.0.14\nanyhow@1.0.104\narc-swap@1.9.2\nargon2@0.5.3\nargon2@0.6.0\narrayvec@0.7.8\nasn1-rs-derive@0.5.1\nasn1-rs-derive@0.6.0\nasn1-rs-impl@0.2.0\nasn1-rs@0.6.2\nasn1-rs@0.7.2\nasync-compression@0.4.42\nasync-trait@0.1.92\natoi_simd@0.18.1\natomic-waker@1.1.2\nautocfg@1.5.1\naxum-core@0.5.6\naxum@0.8.9\nbase16ct@1.0.0\nbase64@0.22.1\nbase64@0.23.1\nbase64ct@1.8.3\nbcrypt-pbkdf@0.11.0\nbindgen@0.72.1\nbit-set@0.8.0\nbit-vec@0.8.0\nbit-vec@0.9.1\nbitflags@1.3.2\nbitflags@2.13.1\nblake2@0.10.6\nblake2@0.11.0\nblock-buffer@0.10.4\nblock-buffer@0.12.1\nblock-padding@0.4.2\nblowfish@0.10.0\nborrow-or-share@0.2.4\nbrotli-decompressor@5.0.3\nbrotli@8.0.4\nbstr@1.14.0\nbumpalo@3.20.3\nbytecount@0.6.9\nbytemuck@1.25.2\nbyteorder-lite@0.1.0\nbyteorder@1.5.0\nbytes@1.12.1\nbzip2-rs@0.1.2\ncaseless@0.2.2\ncbc@0.2.1\ncc@1.4.3\ncexpr@0.6.0\ncfg-if@1.0.4\ncfg_aliases@0.2.2\nchacha20@0.10.2\nchrono@0.4.45\ncipher@0.4.4\ncipher@0.5.2\nclang-sys@1.9.1\ncmac@0.8.0\ncmov@0.5.4\ncolor_quant@1.1.0\ncolorchoice@1.0.5\ncombine@4.6.9\ncompression-codecs@0.4.38\ncompression-core@0.4.32\nconst-oid@0.10.2\nconstant_time_eq@0.6.2\ncore-foundation-sys@0.8.7\ncore-foundation@0.10.1\ncpubits@0.1.1\ncpufeatures@0.2.17\ncpufeatures@0.3.0\ncrc-catalog@2.5.0\ncrc32fast@1.5.0\ncrc@3.4.0\ncrossterm@0.29.0\ncrossterm_winapi@0.9.1\ncrypto-bigint@0.7.10\ncrypto-common@0.1.7\ncrypto-common@0.2.2\ncsv-core@0.1.13\ncsv@1.3.1\nct-codecs@1.1.7\nctr@0.10.1\nctutils@0.4.6\ncurve25519-dalek-derive@0.1.1\ncurve25519-dalek@5.0.0\ndata-encoding@2.11.1\ndbl@0.5.0\ndebug_unsafe@0.1.4\ndefmt-macros@1.1.1\ndefmt-parser@1.0.0\ndefmt@1.1.1\ndelegate@0.13.5\nder-parser@10.0.0\nder-parser@9.0.0\nder@0.8.2\nderanged@0.5.8\nderivative@2.2.0\ndes@0.9.0\ndigest@0.10.7\ndigest@0.11.3\ndisplaydoc@0.2.7\ndoctest-file@1.1.1\ndocument-features@0.2.12\necdsa@0.17.0\ned25519-dalek@3.0.0\ned25519@3.0.0\neither@1.17.0\nelliptic-curve@0.14.1\nemail_address@0.2.9\nencoding_rs@0.8.35\nenum-as-inner@0.6.1\nenum_dispatch@0.3.13\nenv_filter@2.0.0\nenv_logger@0.11.11\nequivalent@1.0.2\nerrno@0.3.14\neuclid@0.22.14\nfallible-iterator@0.3.0\nfallible-streaming-iterator@0.1.9\nfancy-regex@0.19.0\nfast-float2@0.2.4\nfastrand@2.5.0\nfdeflate@0.3.7\nff@0.14.0\nffmpeg-next@9.0.0\nffmpeg-sys-next@9.0.0\nfiat-crypto@0.3.0\nfile-format@0.29.0\nfiletime@0.2.29\nfind-msvc-tools@0.1.11\nflate2@1.1.9\nfloat_eq@1.0.1\nfluent-bundle@0.16.0\nfluent-langneg@0.13.1\nfluent-syntax@0.12.0\nfluent-uri@0.4.1\nfnv@1.0.7\nfoldhash@0.2.0\nform_urlencoded@1.2.3\nfraction@0.15.4\nfutures-channel@0.3.34\nfutures-core@0.3.34\nfutures-executor@0.3.34\nfutures-io@0.3.34\nfutures-macro@0.3.34\nfutures-sink@0.3.34\nfutures-task@0.3.34\nfutures-util@0.3.34\nfutures@0.3.34\ngeneric-array@0.14.7\ngeneric-array@1.4.5\ngetopts@0.2.24\ngetrandom@0.2.17\ngetrandom@0.3.4\ngetrandom@0.4.3\nghash@0.6.0\ngif@0.14.2\nglob@0.3.4\ngroup@0.14.0\nh2@0.4.20\nh3o-bit@0.1.2\nh3o@0.11.1\nhashbrown@0.16.1\nhashbrown@0.17.1\nhashify@0.2.9\nhashlink@0.12.1\nhdbscan@0.12.0\nheck@0.5.0\nhermit-abi@0.5.2\nhex-literal@1.1.0\nhex@0.4.3\nhickory-proto@0.24.4\nhickory-resolver@0.24.4\nhkdf@0.12.4\nhkdf@0.13.0\nhmac@0.12.1\nhmac@0.13.0\nhtml2text@0.17.4\nhtml5ever@0.40.1\nhttp-body-util@0.1.5\nhttp-body@1.1.0\nhttp@1.5.0\nhttparse@1.10.1\nhttpdate@1.0.3\nhybrid-array@0.4.14\nhyper-rustls@0.27.10\nhyper-util@0.1.20\nhyper@1.11.0\niana-time-zone-haiku@0.1.2\niana-time-zone@0.1.65\nicu_collections@2.3.0\nicu_locale_core@2.3.0\nicu_normalizer@2.3.0\nicu_normalizer_data@2.3.0\nicu_properties@2.3.0\nicu_properties_data@2.3.0\nicu_provider@2.3.0\nidna@1.1.0\nidna_adapter@1.2.2\nimage-webp@0.2.4\nimage@0.25.10\nindexmap@2.14.0\ninout@0.1.4\ninout@0.2.4\ninstant-acme@0.8.5\ninterprocess@2.4.3\nintl-memoizer@0.5.3\nintl_pluralrules@7.0.2\nipconfig@0.3.4\nipnet@2.12.2\nis_terminal_polyfill@1.70.2\nitertools@0.13.0\nitoa@1.0.18\njiff-core@0.1.0\njiff-core@1.0.0\njiff-static@0.2.35\njiff-static@1.0.0\njiff-tzdb-platform@1.0.0\njiff-tzdb@1.0.0\njiff@0.2.35\njiff@1.0.0\njni-macros@0.22.4\njni-sys-macros@0.4.1\njni-sys@0.4.1\njni@0.22.4\njs-sys@0.3.104\njsonschema-regex@0.49.9\njsonschema-value@0.49.9\njsonschema@0.49.9\nkamadak-exif@0.6.2\nkdtree@0.7.0\nkeccak@0.2.2\nkem@0.3.0\nkurbo@0.13.1\nlazy_static@1.5.0\nlibc@0.2.189\nlibloading@0.8.9\nlibloading@0.9.0\nlibm@0.2.16\nlibredox@0.1.20\nlibsqlite3-sys@0.39.1\nlinked-hash-map@0.5.6\nlinux-raw-sys@0.12.1\nlitemap@0.8.3\nlitrs@1.0.0\nlock_api@0.4.14\nlog@0.4.33\nlru-cache@0.1.2\nlzma-rs@0.3.0\nmail-parser@0.11.9\nmarkup5ever@0.40.0\nmatchit@0.8.4\nmatrixmultiply@0.3.11\nmd5@0.8.1\nmemchr@2.8.3\nmicromap@0.3.0\nmime@0.3.17\nmime_guess@2.0.5\nminimal-lexical@0.2.1\nminisign@0.9.1\nminiz_oxide@0.8.9\nmio@1.2.2\nml-kem@0.3.3\nmodule-lattice@0.2.3\nmoxcms@0.8.1\nmulter@3.1.0\nmutate_once@0.1.2\nndarray@0.17.2\nnew_debug_unreachable@1.0.6\nnix@0.30.1\nnix@0.31.3\nnom@7.1.3\nnom@8.0.0\nnormpath@1.5.1\nnum-bigint@0.4.8\nnum-bigint@0.5.1\nnum-cmp@0.1.0\nnum-complex@0.4.6\nnum-conv@0.2.2\nnum-integer@0.1.47\nnum-iter@0.1.46\nnum-rational@0.4.2\nnum-traits@0.2.19\nnum@0.4.3\nnum_cpus@1.17.0\nobjc2-core-foundation@0.3.2\nobjc2-system-configuration@0.3.2\noffice_oxide@0.1.17\noid-registry@0.7.1\noid-registry@0.8.1\nonce_cell@1.21.4\nonce_cell_polyfill@1.70.2\nopenssl-probe@0.2.1\nordered-float@5.5.1\nort-sys@2.0.0-rc.12\nort@2.0.0-rc.12\noutref@0.5.2\np256@0.14.0\np384@0.14.0\np521@0.14.0\npageant@0.2.4\nparking_lot@0.12.5\nparking_lot_core@0.9.12\npassword-hash@0.5.0\npassword-hash@0.6.1\npbkdf2@0.12.2\npbkdf2@0.13.0\npem-rfc7468@1.0.0\npem@3.0.6\npem@4.0.0\npercent-encoding@2.3.2\nphc@0.6.1\nphf@0.11.3\nphf@0.14.0\nphf_codegen@0.11.3\nphf_codegen@0.14.0\nphf_generator@0.11.3\nphf_generator@0.14.0\nphf_shared@0.11.3\nphf_shared@0.14.0\npin-project-lite@0.2.17\npkcs5@0.8.1\npkcs8@0.11.0\npkg-config@0.3.34\nplist@1.10.0\npng@0.18.1\npoly1305@0.9.1\npolycool@0.4.0\npolyval@0.7.3\nportable-atomic-util@0.2.7\nportable-atomic@1.15.0\npotential_utf@0.1.6\npowerfmt@0.2.0\nppv-lite86@0.2.21\nprecomputed-hash@0.1.1\nprimefield@0.14.0\nprimeorder@0.14.0\nproc-macro2@1.0.107\npulldown-cmark@0.13.6\npxfm@0.1.30\nquick-error@2.0.1\nquick-xml@0.41.0\nquick-xml@0.42.0\nquote@1.0.47\nr-efi@5.3.0\nr-efi@6.0.0\nrand@0.10.2\nrand@0.8.7\nrand@0.9.5\nrand_chacha@0.3.1\nrand_chacha@0.9.0\nrand_core@0.10.1\nrand_core@0.6.4\nrand_core@0.9.5\nrapidfuzz@0.5.0\nrawpointer@0.2.1\nrcgen@0.13.2\nrcgen@0.14.10\nrecvmsg@1.0.0\nredox_syscall@0.5.18\nref-cast-impl@1.0.26\nref-cast@1.0.26\nreferencing@0.49.9\nregex-automata@0.4.18\nregex-syntax@0.8.11\nregex@1.13.1\nrfc6979@0.6.0\nring@0.17.14\nrpassword@7.5.4\nrsqlite-vfs@0.1.1\nrtoolbox@0.0.5\nrusqlite@0.41.1\nrussh-cryptovec@0.62.0\nrussh-util@0.52.0\nrussh@0.65.0\nrustc-hash@2.1.3\nrustc_version@0.4.1\nrusticata-macros@4.1.0\nrustix@1.1.6\nrustls-native-certs@0.8.5\nrustls-pki-types@1.15.1\nrustls-platform-verifier-android@0.2.0\nrustls-platform-verifier@0.7.1\nrustls-webpki@0.103.16\nrustls@0.23.46\nrustversion@1.0.23\nryu@1.0.23\nsalsa20@0.10.2\nsalsa20@0.11.0\nsame-file@1.0.6\nschannel@0.1.30\nscopeguard@1.2.0\nscrypt@0.11.0\nscrypt@0.12.0\nsec1@0.8.1\nsecurity-framework-sys@2.17.0\nsecurity-framework@3.7.0\nself_cell@1.3.0\nsemver@1.0.28\nserde@1.0.229\nserde_core@1.0.229\nserde_derive@1.0.229\nserde_json@1.0.151\nserde_path_to_error@0.1.20\nserde_spanned@0.6.9\nserde_urlencoded@0.7.1\nserde_yaml_ng@0.10.0\nserdect@0.4.3\nsha1@0.10.7\nsha1@0.11.0\nsha2@0.10.9\nsha2@0.11.0\nsha3@0.12.0\nshake@0.1.0\nshlex@1.3.0\nshlex@2.0.1\nsignal-hook-mio@0.2.5\nsignal-hook-registry@1.4.8\nsignal-hook@0.3.18\nsignature@3.0.0\nsimd-adler32@0.3.10\nsimd_cesu8@1.2.0\nsimdutf8@0.1.5\nsimilar@3.2.1\nsiphasher@1.0.3\nslab@0.4.12\nsmallvec@1.15.2\nsocket2@0.6.5\nsolstone-core-about@2.0.94\nsolstone-core-artifact-download@2.0.94\nsolstone-core-assets@2.0.94\nsolstone-core-auth-flow@2.0.94\nsolstone-core-backfill-cli@2.0.94\nsolstone-core-backup-cli@2.0.94\nsolstone-core-backup-runtime@2.0.94\nsolstone-core-backup-web@2.0.94\nsolstone-core-backup@2.0.94\nsolstone-core-brain-cli@2.0.94\nsolstone-core-brain-owner@2.0.94\nsolstone-core-brain@2.0.94\nsolstone-core-callosum@2.0.94\nsolstone-core-ced-analyze@2.0.94\nsolstone-core-ced-sys@2.0.94\nsolstone-core-chatgpt-auth@2.0.94\nsolstone-core-check@2.0.94\nsolstone-core-cli-boundary@2.0.94\nsolstone-core-cli-copy@2.0.94\nsolstone-core-cli@2.0.94\nsolstone-core-convey-body@2.0.94\nsolstone-core-convey-config@2.0.94\nsolstone-core-convey-http@2.0.94\nsolstone-core-convey-shell@2.0.94\nsolstone-core-cortex-client@2.0.94\nsolstone-core-cortex@2.0.94\nsolstone-core-depict@2.0.94\nsolstone-core-describe-categories@2.0.94\nsolstone-core-describe@2.0.94\nsolstone-core-distribution@2.0.94\nsolstone-core-dns@2.0.94\nsolstone-core-doc-extract@2.0.94\nsolstone-core-doctor@2.0.94\nsolstone-core-email@2.0.94\nsolstone-core-entities@2.0.94\nsolstone-core-entity-matching@2.0.94\nsolstone-core-entity@2.0.94\nsolstone-core-facets-web@2.0.94\nsolstone-core-facets@2.0.94\nsolstone-core-ffmpeg-build-support@2.0.94\nsolstone-core-format@2.0.94\nsolstone-core-generate-wire@2.0.94\nsolstone-core-generate@2.0.94\nsolstone-core-grab@2.0.94\nsolstone-core-handoff-nonce@2.0.94\nsolstone-core-health-web@2.0.94\nsolstone-core-home-web@2.0.94\nsolstone-core-home@2.0.94\nsolstone-core-import-host@2.0.94\nsolstone-core-import-sources@2.0.94\nsolstone-core-import-web@2.0.94\nsolstone-core-import@2.0.94\nsolstone-core-indexer-query@2.0.94\nsolstone-core-indexer-store@2.0.94\nsolstone-core-indexer-todo@2.0.94\nsolstone-core-indexer@2.0.94\nsolstone-core-ingest-contract@2.0.94\nsolstone-core-ingest-resolve@2.0.94\nsolstone-core-ingest@2.0.94\nsolstone-core-installation-identity@2.0.94\nsolstone-core-installed-payload@2.0.94\nsolstone-core-journal-app@2.0.94\nsolstone-core-journal-archive@2.0.94\nsolstone-core-journal-bin@2.0.94\nsolstone-core-journal-cli@2.0.94\nsolstone-core-journal-config-write@2.0.94\nsolstone-core-journal-config@2.0.94\nsolstone-core-journal-io@2.0.94\nsolstone-core-journal-link@2.0.94\nsolstone-core-journal-stats-cli@2.0.94\nsolstone-core-journal@2.0.94\nsolstone-core-linked-share@2.0.94\nsolstone-core-local-endpoint@2.0.94\nsolstone-core-local@2.0.94\nsolstone-core-location@2.0.94\nsolstone-core-maintenance@2.0.94\nsolstone-core-map-web@2.0.94\nsolstone-core-mcp-audit@2.0.94\nsolstone-core-mcp-endpoint@2.0.94\nsolstone-core-memory-original@2.0.94\nsolstone-core-npy@2.0.94\nsolstone-core-nvattest-authority@2.0.94\nsolstone-core-oauth@2.0.94\nsolstone-core-observe-audio@2.0.94\nsolstone-core-offload@2.0.94\nsolstone-core-operational-logs@2.0.94\nsolstone-core-origin@2.0.94\nsolstone-core-pdf@2.0.94\nsolstone-core-photos-library@2.0.94\nsolstone-core-possible-names@2.0.94\nsolstone-core-processing-record@2.0.94\nsolstone-core-profile-web@2.0.94\nsolstone-core-push@2.0.94\nsolstone-core-records-web@2.0.94\nsolstone-core-removals@2.0.94\nsolstone-core-repository-contracts@2.0.94\nsolstone-core-reprocess-cli@2.0.94\nsolstone-core-retention-cli@2.0.94\nsolstone-core-retention-client@2.0.94\nsolstone-core-retention@2.0.94\nsolstone-core-segment-cli@2.0.94\nsolstone-core-segment@2.0.94\nsolstone-core-sense@2.0.94\nsolstone-core-service-legacy-evidence@1.0.22\nsolstone-core-service-unit@2.0.94\nsolstone-core-serving@2.0.94\nsolstone-core-settings-web@2.0.94\nsolstone-core-setup@2.0.94\nsolstone-core-skill-state@2.0.94\nsolstone-core-social-memory@2.0.94\nsolstone-core-sol-bin@2.0.94\nsolstone-core-sol-client-cli@2.0.94\nsolstone-core-sol-client@2.0.94\nsolstone-core-sol-link@2.0.94\nsolstone-core-sol@2.0.94\nsolstone-core-sound-tags@2.0.94\nsolstone-core-speaker-id@2.0.94\nsolstone-core-speaker-resolve@2.0.94\nsolstone-core-speakers-analyze@2.0.94\nsolstone-core-speakers-onnx@2.0.94\nsolstone-core-speakers@2.0.94\nsolstone-core-spl@2.0.94\nsolstone-core-spp-attest@2.0.94\nsolstone-core-spp-ratls@2.0.94\nsolstone-core-stats-web@2.0.94\nsolstone-core-streams-cli@2.0.94\nsolstone-core-support-web@2.0.94\nsolstone-core-system-health@2.0.94\nsolstone-core-system@2.0.94\nsolstone-core-talent-cli@2.0.94\nsolstone-core-talent-config@2.0.94\nsolstone-core-talent-runtime@2.0.94\nsolstone-core-talents@2.0.94\nsolstone-core-think-cli@2.0.94\nsolstone-core-thinking-copy@2.0.94\nsolstone-core-thinking@2.0.94\nsolstone-core-time@2.0.94\nsolstone-core-tokens@2.0.94\nsolstone-core-top@2.0.94\nsolstone-core-transcribe-cli@2.0.94\nsolstone-core-transcribe@2.0.94\nsolstone-core-transcripts-web@2.0.94\nsolstone-core-transcripts@2.0.94\nsolstone-core-trash@2.0.94\nsolstone-core-update@2.0.94\nsolstone-core-user-skill@2.0.94\nsolstone-core-vad-analyze@2.0.94\nsolstone-core-vulkan-probe@2.0.94\nsolstone-core-win-dll-load@2.0.94\nsolstone-core-win-owner-rail@2.0.94\nsolstone-core-window-catalog@2.0.94\nsolstone-core@2.0.94\nspin@0.9.9\nspki@0.8.1\nspl-core@0.1.0\nspl-home@0.1.0\nspl-transport@0.1.0\nsponge-cursor@0.1.0\nsqlite-wasm-rs@0.5.5\nssh-cipher@0.3.0\nssh-encoding@0.3.0\nssh-key@0.7.0-rc.11\nstable_deref_trait@1.2.1\nstring_cache@0.11.0\nstring_cache_codegen@0.11.2\nstrum@0.28.0\nstrum_macros@0.28.0\nsubtle@2.6.1\nsvgtypes@0.16.1\nsyn@1.0.109\nsyn@2.0.119\nsyn@3.0.3\nsync_wrapper@1.0.2\nsynstructure@0.13.2\ntar@0.4.46\ntemp-env@0.3.6\ntempfile@3.27.0\ntendril@0.5.1\nthiserror-impl@1.0.69\nthiserror-impl@2.0.20\nthiserror@1.0.69\nthiserror@2.0.20\ntime-core@0.1.9\ntime-macros@0.2.32\ntime@0.3.55\ntinystr@0.8.4\ntinyvec@1.12.0\ntinyvec_macros@0.1.1\ntokio-macros@2.7.2\ntokio-rustls@0.26.4\ntokio-tungstenite@0.26.2\ntokio-util@0.7.19\ntokio@1.53.3\ntoml_datetime@0.6.11\ntoml_edit@0.22.27\ntoml_write@0.1.2\ntower-http@0.6.11\ntower-layer@0.3.3\ntower-service@0.3.3\ntower@0.5.3\ntracing-attributes@0.1.31\ntracing-core@0.1.36\ntracing@0.1.44\ntry-lock@0.2.5\ntungstenite@0.26.2\ntype-map@0.5.1\ntyped-path@0.13.0\ntypenum@1.20.1\nunic-langid-impl@0.9.6\nunic-langid@0.9.6\nunicase@2.9.0\nunicode-general-category@1.1.0\nunicode-ident@1.0.24\nunicode-normalization@0.1.25\nunicode-width@0.2.2\nunicode-xid@0.2.6\nunicode_names2@1.3.0\nunicode_names2_generator@1.3.0\nunidecode@0.3.0\nuniversal-hash@0.6.1\nunsafe-libyaml@0.2.11\nuntrusted@0.9.0\nureq-proto@0.6.1\nureq@3.4.0\nurl@2.5.9\nutf-8@0.7.6\nutf8-zero@0.8.1\nutf8_iter@1.0.4\nutf8parse@0.2.2\nuuid-simd@0.8.0\nuuid@1.24.1\nvcpkg@0.2.15\nvelopack@1.2.0\nversion_check@0.9.5\nvsimd@0.8.0\nwait-timeout@0.2.1\nwaitpid-any@0.3.0\nwalkdir@2.5.0\nwant@0.3.2\nwasi@0.11.1+wasi-snapshot-preview1\nwasip2@1.0.4+wasi-0.2.12\nwasm-bindgen-futures@0.4.77\nwasm-bindgen-macro-support@0.2.127\nwasm-bindgen-macro@0.2.127\nwasm-bindgen-shared@0.2.127\nwasm-bindgen@0.2.127\nweb-sys@0.3.104\nweb_atoms@0.3.0\nwebpki-root-certs@1.0.9\nwebpki-roots@0.26.11\nwebpki-roots@1.0.10\nwebview2-com-macros@0.8.1\nwebview2-com-sys@0.38.2\nwebview2-com@0.38.2\nweezl@0.1.12\nwhoami@2.1.2\nwidestring@1.2.1\nwinapi-i686-pc-windows-gnu@0.4.0\nwinapi-util@0.1.11\nwinapi-x86_64-pc-windows-gnu@0.4.0\nwinapi@0.3.9\nwindows-collections@0.2.0\nwindows-collections@0.3.2\nwindows-core@0.61.2\nwindows-core@0.62.2\nwindows-future@0.2.1\nwindows-future@0.3.2\nwindows-implement@0.60.2\nwindows-interface@0.59.3\nwindows-link@0.1.3\nwindows-link@0.2.1\nwindows-numerics@0.2.0\nwindows-numerics@0.3.1\nwindows-result@0.3.4\nwindows-result@0.4.1\nwindows-strings@0.4.2\nwindows-strings@0.5.1\nwindows-sys@0.52.0\nwindows-sys@0.59.0\nwindows-sys@0.61.2\nwindows-targets@0.52.6\nwindows-threading@0.1.0\nwindows-threading@0.2.1\nwindows@0.61.3\nwindows@0.62.2\nwindows_aarch64_gnullvm@0.52.6\nwindows_aarch64_msvc@0.52.6\nwindows_i686_gnu@0.52.6\nwindows_i686_gnullvm@0.52.6\nwindows_i686_msvc@0.52.6\nwindows_x86_64_gnu@0.52.6\nwindows_x86_64_gnullvm@0.52.6\nwindows_x86_64_msvc@0.52.6\nwinnow@0.7.15\nwit-bindgen@0.57.1\nwnaf@0.14.1\nwriteable@0.6.4\nx509-parser@0.16.0\nx509-parser@0.18.1\nxattr@1.6.1\nxml@1.3.0\nyasna@0.5.2\nyasna@0.6.0\nyoke-derive@0.8.2\nyoke@0.8.3\nzerocopy-derive@0.8.56\nzerocopy@0.8.56\nzerofrom-derive@0.1.7\nzerofrom@0.1.8\nzeroize@1.9.0\nzeroize_derive@1.5.0\nzerotrie@0.2.5\nzerovec-derive@0.11.4\nzerovec@0.11.7\nzip@9.9.0\nzlib-rs@0.6.6\nzmij@1.0.23\nzopfli@0.8.3\nzune-core@0.5.3\nzune-jpeg@0.5.15",
    cargoLockCount: 764,
    cargoLockRev: "9de927990",
    cargoLockUrl: GH + "/solstone-journal/blob/main/core/Cargo.lock",

    /* Representative crate role annotations for real Cargo.lock hits */
    crateRoles: {
      tokio: "async runtime (local I/O & timers)",
      rusqlite: "embedded SQLite + FTS5 full-text index",
      rustls: "TLS 1.3 & inner CA-pinned mTLS transport",
      ring: "SHA-256 receipts, AEAD & Ed25519 verification",
      "ed25519-dalek": "Ed25519 signature verification",
      serde: "JSON / JSONL plain-file serialization",
      serde_json: "chronicle & MCP audit serialization",
      ort: "local ONNX runtime (FireRedVAD, pyannote, WeSpeaker)",
      axum: "local HTTP / MCP OAuth 2.1 endpoint",
      "tokio-tungstenite": "WebSocket carrier for private network",
      image: "image decoding & 64-bit dHash winnowing",
      zeroize: "scrubbing key material from Rust memory buffers",
      sha2: "SHA-256 hashing",
      clap: "CLI argument parsing",
      tracing: "local structured diagnostic logs (not remote telemetry)",
      syn: "Rust proc-macro compile-time dependency",
      libc: "OS syscall bindings"
    },

    /* Signed DSSE release record example grounded in solstone-transparency/protocol/release-record-v1.md + tuf-root.json */
    dsseRecord: {
      schema: "solstone-transparency/release-record/v1",
      product: "solstone-journal",
      artifact: "solstone-journal-aarch64-apple-darwin.tar.gz (example release artifact)",
      sha256: "3d8e71a9c4b02f68e5519a03d71f84b260c91a44e8c23b75f910a6d4e21b88c0",
      sha256Tampered: "3d8e71a9c4b02f68e5519a03d71f84b260c91a44e8c23b75f910a6d4e21b88c1",
      predicateType: "https://transparency.solstone.app/predicates/v1/release-record",
      rootKeyId: "050ecd6f44be9fefb96e67f07a568c838c747f2d7e9289d517b8797a04405606",
      targetsKeyId: "a727e3fe48a66ff9475cdaefec290265f6767d72d06b3693a27815ef92240b5d",
      tufRootVersion: 1,
      doesProve: [
        "that the candidate archive's SHA-256 matches the artifact digest inside the signed DSSE release record.",
        "when verified offline with solstone-transparency and TUF root v1, that an authorized targets key signed that release record.",
        "that the archive bytes were not altered after that artifact digest was recorded."
      ],
      doesNotProve: [
        "this page does not hold full archive bytes or verify the Ed25519 signature locally; run solstone-transparency or check trust.solstone.app to verify real artifacts.",
        "a signed release record is not an independent reproducible build or proof that the Rust source has zero bugs.",
        "it does not protect unpacked files from other software running under the same unlocked OS account."
      ]
    },

    /* Protocol layer diagram for Trace Stage 2 (grounded directly in spl/proto/framing.md, not to scale) */
    packetSpans: [
      {
        id: "outer_tls",
        label: "1 · outer TLS 1.3",
        layerTag: "phone <-> relay edge",
        hex: "TLS 1.3 record (terminated at relay)",
        tone: "meta",
        relaySees: "terminates at the Cloudflare / relay edge so the WebSocket upgrade can route to the journal's session.",
        deskSees: "carrier transport only; never trusted for journal privacy.",
        note: "protects the connection from local coffee-shop Wi-Fi."
      },
      {
        id: "ws_frame",
        label: "2 · WebSocket carrier",
        layerTag: "Durable Object route",
        hex: "WS binary frames (opcode 0x02)",
        tone: "meta",
        relaySees: "endpoint addresses, journal route (paired session for crablike · cosmos), connection timing, and byte counts.",
        deskSees: "opaque byte stream forwarded untouched into the inner TLS 1.3 engine.",
        note: "this is the relay's entire visibility: metadata and opaque bytes."
      },
      {
        id: "inner_mtls",
        label: "3 · inner mTLS 1.3",
        layerTag: "phone <-> desk (pinned CA)",
        hex: "TLS 1.3 ciphertext (X25519MLKEM768 hybrid or P-384 key exchange; AES-256-GCM / ChaCha20-Poly1305)",
        tone: "cipher",
        relaySees: "indistinguishable ciphertext. the relay holds neither the phone's client certificate key nor William's desk key.",
        deskSees: "verifies the peer leaf signature against the CA fingerprint pinned at pairing, then decrypts.",
        note: "end-to-end authenticated between paired devices (spl-transport + spl-home)."
      },
      {
        id: "aead_tag",
        label: "4 · per-record AEAD tag",
        layerTag: "16 B per TLS record",
        hex: "16-byte AEAD authentication tag",
        tone: "cipher",
        relaySees: "16-byte authentication tag on each inner TLS 1.3 record; any bit flipped in transit fails verification immediately.",
        deskSees: "rejects altered records inside rustls before any byte reaches the mux parser or disk.",
        note: "authenticates each inner TLS record, not the outer relay route."
      },
      {
        id: "mux_hdr",
        label: "5 · inside inner TLS: SPL mux + ingest",
        layerTag: "8 B mux hdr + HTTP/1.1",
        hex: "stream_id (u32) | flags (u8) | length (u24) -> payload",
        tone: "plain",
        relaySees: "invisible to the relay: SPL mux framing lives inside inner TLS 1.3 (spl/proto/framing.md).",
        deskSees: "demultiplexes concurrent streams (HTTP ingest, images, SSE, WebSocket) and delivers talk/170500_720/audio.jsonl + SHA-256 receipt.",
        note: "relay never parses mux frames or sees stream_id values."
      }
    ],

    /* Custody X-ray reference matrix for Trace finale */
    xrayParties: [
      {
        id: "william_disk",
        slug: "desk",
        label: "William's computer",
        summary: "full owner custody. plain files on disk, local SQLite FTS5 index, and pairing keys live here. enable FileVault, BitLocker, or LUKS; full-disk encryption protects storage at rest, not files open to same-account software while unlocked.",
        cells: {
          files: { level: "reads_plain", tag: "reads plaintext", detail: "chronicle/20251206/ JPEGs, audio.jsonl, and Markdown notes readable with any standard tool." },
          transit: { level: "reads_plain", tag: "decrypts inner mTLS", detail: "holds the paired key for crablike · cosmos; computes SHA-256 and returns the written receipt." },
          thinking: { level: "reads_plain", tag: "local or gated off-device", detail: "runs local models directly, sends to your chosen API key under that provider's terms, or checks hardware measurements before confidential processing." },
          memory: { level: "reads_plain", tag: "local FTS5 & registry", detail: "SQLite FTS5 BM25 index (indexer/journal.sqlite), 8-tier entity matcher, and salience graph built locally from surviving chronicle entries." },
          backup: { level: "reads_plain", tag: "encrypts pre-upload", detail: "holds the restic repository key and encrypts packs locally before bytes leave the computer." },
          push: { level: "reads_plain", tag: "decrypts 1,053 B on phone", detail: "the paired phone unseals the 1,053-byte AEAD notification envelope (title, body, open) locally." }
        }
      },
      {
        id: "sol_relay",
        slug: "relay",
        label: "the relay sol pbc runs",
        summary: "the relay sees endpoint addresses, the journal route, connection times and byte counts. journal content stays encrypted between your paired devices. the relay can delay or drop traffic, never decrypt it.",
        cells: {
          files: { level: "outside", tag: "outside this path", detail: "never touches or stores your chronicle folder." },
          transit: { level: "metadata", tag: "connection metadata + ciphertext", detail: "sees endpoint addresses, journal route, timing, byte counts, and opaque inner TLS 1.3 ciphertext." },
          thinking: { level: "outside", tag: "outside this path", detail: "not in the model-inference path." },
          memory: { level: "outside", tag: "outside this path", detail: "never queries SQLite FTS5 or entity records." },
          backup: { level: "outside", tag: "outside this path", detail: "separate optional service; relay carries no backup packs." },
          push: { level: "outside", tag: "outside this path", detail: "separate from sync relay: iPhone push uses a separate push hop sol pbc runs on Cloudflare's network before APNs; Android push uses direct RFC 8291 Web Push." }
        }
      },
      {
        id: "confidential",
        slug: "room",
        label: "confidential processing",
        summary: "runs on AMD SEV-SNP and NVIDIA H100 confidential GPUs in Microsoft Azure. the hardware signs what it booted. your journal checks that signature and sends only to the published build, which is set up to keep nothing you send. no content is retained · no human reviews it · nothing is used to train · logs held in memory and carrying no content.",
        cells: {
          files: { level: "outside", tag: "outside this path", detail: "never holds a copy of your journal on disk." },
          transit: { level: "ephemeral", tag: "RA-TLS into confidential VM", detail: "TLS session terminates inside AMD SEV-SNP / NVIDIA H100 confidential memory in Microsoft Azure after hardware quote and booted VM PCR verification." },
          thinking: { level: "ephemeral", tag: "reads in memory, retains nothing", detail: "reads one request in volatile encrypted memory while answering; no content is retained, no human reviews it, nothing is used to train, and logs stay in memory carrying no content." },
          memory: { level: "outside", tag: "outside this path", detail: "no access to SQLite FTS5 beyond excerpts explicitly included in a single request." },
          backup: { level: "outside", tag: "outside this path", detail: "never touches encrypted backups." },
          push: { level: "outside", tag: "outside this path", detail: "never sends push notifications." }
        }
      },
      {
        id: "backup_store",
        slug: "backup",
        label: "encrypted backup storage",
        summary: "encrypted restic packs created before bytes leave your computer (on encrypted backup operated by sol pbc at $48/yr or your own S3-compatible bucket or disk). unreadable without your key, though storage still sees pack sizes, counts, and sync times.",
        cells: {
          files: { level: "ciphertext", tag: "ciphertext packs", detail: "holds encrypted restic data and tree packs; cannot read 'Twelve pound thirteen' or view original.jpg." },
          transit: { level: "ciphertext", tag: "ciphertext over TLS", detail: "receives only pre-encrypted packs." },
          thinking: { level: "outside", tag: "outside this path", detail: "never sees prompts or model outputs in plaintext." },
          memory: { level: "outside", tag: "outside this path", detail: "chronicle files are backed up; SQLite FTS5 rebuilds locally from surviving files." },
          backup: { level: "metadata", tag: "ciphertext + pack metadata", detail: "sees pack count, byte sizes, and sync schedule; weekly restic check --read-data-subset={week}/52 pulls back and verifies 1/52 of packs locally." },
          push: { level: "outside", tag: "outside this path", detail: "not involved in notifications." }
        }
      },
      {
        id: "claude_agent",
        slug: "claude",
        label: "Claude (company-only grant)",
        summary: "an external MCP agent authorized via OAuth 2.1 for the company facet only. unchecked facets return no hits and no hidden-hit count, while granted company excerpts are sent to Claude as plaintext under Anthropic's provider terms.",
        cells: {
          files: { level: "outside", tag: "no raw disk access", detail: "cannot browse chronicle/ directly; calls only typed MCP tools; save_memory writes only into its own agent-memory stream." },
          transit: { level: "metadata", tag: "MCP HTTPS passthrough only", detail: "connects over HTTPS to William's random 8-character solstone.me address (e.g. k7m4p6q2.solstone.me; TLS terminates on William's desk; edge sees SNI, addresses, timing, volume)." },
          thinking: { level: "reads_granted", tag: "external provider terms", detail: "Anthropic's model processes the granted excerpts Claude receives, subject to Anthropic's terms and retention rules." },
          memory: { level: "reads_granted", tag: "reads granted excerpts", detail: "receives plaintext excerpts from company (e.g. #meeting_170500_720); searching 'Anne' with stratford unchecked returns [] with no hidden count." },
          backup: { level: "outside", tag: "outside this path", detail: "no backup access." },
          push: { level: "outside", tag: "outside this path", detail: "no push access." }
        }
      },
      {
        id: "push_vendors",
        slug: "push",
        label: "Apple / Google push",
        summary: "delivers short owner notifications sealed inside a 1,053-byte AEAD envelope (title, body, open), never audio segments or sync traffic. Android uses direct RFC 8291 Web Push (sol pbc out of the path); iPhone routes through a push hop sol pbc runs on Cloudflare's network before APNs.",
        cells: {
          files: { level: "outside", tag: "outside this path", detail: "never touches journal files." },
          transit: { level: "outside", tag: "outside this path", detail: "never carries audio segments or sync traffic." },
          thinking: { level: "outside", tag: "outside this path", detail: "never sees prompts or model outputs." },
          memory: { level: "outside", tag: "outside this path", detail: "never sees search or entity data." },
          backup: { level: "outside", tag: "outside this path", detail: "never touches backups." },
          push: { level: "ciphertext", tag: "1,053 B AEAD envelope + token", detail: "receives device push token, delivery metadata, and a 1,053-byte encrypted notification envelope; zero notification prose in plaintext. iPhone passes through a push hop sol pbc runs on Cloudflare's network before APNs; Android goes directly via RFC 8291 Web Push." }
        }
      }
    ]
  };
})();
