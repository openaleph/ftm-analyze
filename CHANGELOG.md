## 5.4.2-rc.1 (2026-12-16)

### Feat

- **analyzer**: re-introduce the fasttext model (mixed feelings)

### Fix

- **analysis**: adapt tests to slimmed spacy NER pipeline

## 5.4.2-rc.0 (2026-12-09)

### Feat

- **ci**: switch to commitizen, release workflow
- **analyzer**: use upstream shingles lib, refactor annotation with Decorator

### Fix

- **ci**: tweak documentation build, drop fasttext model

## 5.4.1 (2026-11-27)

## 5.4.1-rc1 (2026-11-25)

## 5.4.0 (2026-11-16)

### Feat

- **docs**: describe spacy model swap
- **analyzer**: call juditha batch resolver

### Fix

- **analysis**: don't resolve already extracted names
- **analyze**: namespace the ids of created entities in OpenAleph

## 5.4.0-rc3 (2026-11-05)

### Fix

- **analysis**: drop refine locations entirely

## 5.4.0-rc2 (2026-11-05)

## 5.4.0-rc1 (2026-11-03)

### Feat

- extract known names via juditha
- **make**: publish documentation

### Refactor

- one-pass NER, known names merge by pos, disable fasttext

## 5.3.3-rc1 (2026-09-09)

## 5.3.2 (2026-08-24)

## 5.3.2-rc6 (2026-08-24)

## 5.3.2-rc5 (2026-08-24)

## 5.3.2-rc4 (2026-08-22)

### Fix

- **deps**: try to fix weird poetry export

## 5.3.2-rc3 (2026-08-22)

### Feat

- **tasks**: add tracer

### Fix

- **docker**: use pip --no-deps
- **deps**: pin spacy

## 5.3.2-rc1 (2026-08-21)

### Fix

- **make**: adapt new memorious cli

## 5.3.1 (2026-07-29)

## 5.3.1-rc4 (2026-07-17)

### Fix

- **docker**: link C++ sdist builds with g++ on python 3.14

## 5.3.1-rc3 (2026-07-16)

### Feat

- **analyzer**: don't NER on tables
- provide gpu docker and py3.14

### Fix

- **docker**: cache pip properly and use torch cpu

## 5.3.1-rc2 (2026-07-01)

## 5.3.1-rc1 (2026-06-29)

### Feat

- **analyzer**: speed up table analysis
- **cache**: hold all spacy models in process

### Fix

- **docker**: pull in click dependency

## 5.3.0 (2026-05-22)

## 5.3.0-rc3 (2026-05-17)

## 5.3.0-rc2 (2026-05-17)

### Refactor

- mkdocs -> zensical

## 5.3.0-rc1 (2026-05-07)

### Refactor

- Annotations

## 5.2.1 (2026-04-08)

## 5.2.1-rc2 (2026-04-08)

## 5.2.0 (2026-03-04)

## 5.2.0-rc7 (2026-03-02)

## 5.2.0-rc6 (2026-03-02)

## 5.2.0-rc5 (2026-03-02)

## 5.2.0-rc4 (2026-02-27)

## 5.2.0-rc3 (2026-02-25)

### Fix

- **tasks**: Fix retry parameter

### Perf

- **tasks**: Load entities lazy and strip down defer payloads

## 5.2.0-rc2 (2026-02-25)

## 5.2.0-rc1 (2026-02-23)

### Feat

- **extract**: Add gliner

### Fix

- **tasks**: Add retry value
- **analyzer**: Always return entity

### Refactor

- Refactor build for multi-stages and model targets
- **extract**: Split into modules

## 5.1.0 (2025-12-19)

### Fix

- **refine**: Fix wrong import

## 5.1.0-rc7 (2025-12-17)

## 5.1.0-rc6 (2025-12-16)

## 5.1.0-rc5 (2025-12-05)

## 5.1.0-rc4 (2025-11-07)

### Fix

- **analyzer**: Handle empty extraction keys

## 5.1.0-rc3 (2025-11-05)

## 5.1.0-rc2 (2025-11-04)

## 5.1.0-rc1 (2025-10-24)

### Feat

- **cli**: Add analyze-text debug command
- **analyze**: Add flag to refine mentions via geonames

## 5.0.0 (2025-09-01)

## 5.0.0-rc5 (2025-09-01)

### Feat

- ♻️ Refactor Analyzer, add name classification heuristics

### Fix

- That was dump probably

## 5.0.0-rc4 (2025-08-28)

### Feat

- **aggregator**: Validate names against known tokens

### Fix

- **tasks**: Only defer to_index if there is something

### Refactor

- Simplify annotations
- Add flair and BERT transfoprmers as NER options

### Perf

- **analyzer**: Test names first before resolving

## 5.0.0-rc3 (2025-08-11)

## 5.0.0rc2 (2025-08-07)

## 5.0.0rc1 (2025-08-03)

### Feat

- Annotate rigour symbols

### Fix

- **aggregator**: Check for name-like values

## v0.0.6 (2025-07-29)

## v0.0.5 (2025-07-24)

### Fix

- Properly extract locationMentioned
- **tasks**: Fix writer
- Settings
- **annotate**: Relax cleaning regex

## v0.0.4 (2025-07-21)

### Feat

- Annotate extracted patterns, names and mentions into `indexText`
- Annotate fulltext with juditha results

## v0.0.3 (2025-07-01)

### Feat

- **tasks**: Optionally defer analyzed entities to index
- **tasks**: Add openaleph task
- Integrate juditha

### Fix

- well

## v0.0.1 (2025-06-06)

### Feat

- Make it actually work
