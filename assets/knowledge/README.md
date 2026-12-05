# Knowledge base

Markdown files in this folder are indexed by the on-device AI assistant (RAG).
To add knowledge, drop a new `.md` file here — no code changes needed.

## File format

Each file starts with YAML front matter:

```yaml
---
title: Human-readable title (shown as the source under AI answers)
language: en        # en, ru, tr, tk
category: first-aid # emergency, first-aid, connectivity, app-help, ...
last_reviewed: 2026-12-01
sources:
  - https://link-to-where-the-information-comes-from
---
```

## Writing tips

- Use `#` and `##` headings: chunks are split by headings, and the heading becomes part of the
  source shown to the user. One topic per section.
- Short sections (a few paragraphs or one list) work best for retrieval.
- Put the most important action first ("Call an ambulance", then details).
- For safety topics, use trusted sources and fill in `sources` and `last_reviewed`.
- The same topic can exist in several languages as separate files
  (`first_aid_basics.md`, `first_aid_basics.ru.md`).

## Current files

| File | Topic |
|---|---|
| `emergency_contacts.md` | Emergency phone numbers in Turkmenistan, what to say when calling |
| `first_aid_basics.md` | CPR, recovery position, choking, bleeding, burns, stroke, heart attack, fractures |
| `heat_and_water.md` | Dehydration, heat exhaustion, heat stroke |
| `offline_communication.md` | How the mesh works, range, battery, emergency messages, offline AI |
| `app_help.md` | Adding friends, safety numbers, ticks, media limits, Share my model / Ask nearby phones |
| `bites_and_stings.md` | Snake bites and scorpion stings: what to do and what not to do |
| `cold_and_hypothermia.md` | Hypothermia, frostbite, staying warm |
| `earthquake_safety.md` | Drop, Cover, Hold on; after the shaking |
| `lost_outdoors.md` | Staying put, water and shade, signalling for help |

The AI accuracy test (`lib/features/ai/data/metrics/eval_set.dart`) asks questions about these
files. If you change a fact here, update the matching question there; a unit test checks that
the guide still contains every expected fact.
