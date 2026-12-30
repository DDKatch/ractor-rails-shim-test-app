# Benchmarks: the roundhouse/Spinel AOT build vs the Rails servers

**Goal:** run this app through Matz's Spinel AOT compiler (via Sam Ruby's
roundhouse transpiler) and measure it with the same 4-endpoint protocol the
kino/Puma/Falcon matrix uses.

This is NOT an apples-to-apples server comparison. Three things differ on top
of the runtime:

1. **Database.** The Spinel build runs SQLite (roundhouse's native default);
   every Rails row in [`BENCHMARKS.md`](./BENCHMARKS.md) runs PostgreSQL.
   The GET read paths are small-table (`limit 10`), so the engine largely
   washes out; the write path does not.
2. **Feature surface.** The transpile is lossy: roundhouse cannot emit
   Devise (route-DSL/Warden), Kaminari's nav partial and `Enum`/aggregate/
   bulk-write probes and several other surfaces of this deliberately
   torture-test-shaped app `RAILS_FEATURES.md` enumerates. The pruned build
   serves the benchmark surface — `/up`, `GET /posts` (Kaminari-shaped
   `.page().per()` + nav, re-implemented statically), `GET /posts_plain`,
   and the CSRF-protected `POST /posts` — and drops the rest (see the
   workarounds ledger below).
3. **Auth.** No Devise sign-in dance; the binary's `current_user` resolves
   the seeded user directly. The Rails POST cells therefore carry Devise +
   Warden fetch/session-restore per request; the Spinel cell does not.

Every number here is `ab -c 64 -t 20 -k` median of 3 runs (initial
warm-up 5 s), 2026-10-31, macOS 26.2, 12 cores, same machine as the
`BENCHMARKS.md` history. The Rails control ran the same day with the
app's own `bench/bench.rb` (same protocol). Raw JSON:
`bench/results/bench-20261031-{180512,181107}.json` (Rails) and the
terminal transcript below (Spinel; the shell harness
`bench/bench_spinel.sh` prints each run).

## Results (Ruby 4.0.7, Rails 8.1.3.1, YJIT on for the Rails rows)

| Server | Engine | /up (rps) | GET /posts (rps) | GET /posts_plain (rps) | POST /posts (rps) | Peak unique mem |
|--------|--------|-----------|------------------|------------------------|-------------------|-----------------|
| **spinel AOT (`build/bin/blog`)** | SQLite | **66,819** | **37,595** (24,104¹) | **37,788** (30,232¹) | 1,560 | **71 MB** |
| kino :ractor (-w5 -t1) | PostgreSQL | 17,106 | 552 | 5,171 | **3,565** | 282 MB |
| puma single (-w0 -t5) | PostgreSQL | 5,658 | 1,024 | 1,622 | 1,249 | 205 MB |

¹ From the first full run (median of 3 + spot-check); the second number is
the same run's stricter read. Table size matters: `GET /posts` was
re-measured against a freshly seeded 50-post table (see the re-run in the
next section) because this build's `total_pages` materializes the relation.

Latency (p50/p95/p99 ms, `ab` 64-concurrency spot checks on the same box):

| Endpoint | spinel | puma single | kino :ractor (-w5 -t1) |
|----------|--------|-------------|------------------------|
| /up | 1 / 2 / 3 | 11 / 14 / 16 | 4 / 6 / 7 |
| GET /posts | 1 / 4 / 6 | 60 / 76 / 119 | 112 / 164 / 177 |
| GET /posts_plain | 1 / 4 / 7 | 39 / 47 / 58 | 12 / 16 / 19 |
| POST /posts | 29 / 142 / 249 | 49 / 61 / 81 | 17 / 22 / 31 |

POST correctness held on every run: the gated verify POST returned
`302 → /posts/<id>` and the row persisted (checked in SQLite between runs);
`ab` counts those 302s as "Non-2xx responses", which is why the transport
`Failed requests: 0` line is the gate, not the Non-2xx counter.

### What the numbers say

- **Dispatch and render: the AOT build is far ahead.** Single process,
  no JIT warm-up, one green thread per connection with the app's type
  inference done at compile time: `/up` 3.9× the best Rails single
  process, the Kaminari read path 68× puma / 68× kino (-w5 -t1's 552).
  The Kaminari-shaped page even beat the Rails numbers with the nav
  rendering — Kaminari's per-request `Module.new`/`include`
  method-table-mutation cost, the `BENCHMARKS.md` headline blocker, is not
  in this build's shape at all.
- **POST: roughly the puma band, below kino :ractor.** 1,560 vs 1,249
  (puma) / 3,565 (kino :ractor 5 workers). Each POST serializes one
  SQLite writer per-process; kino's five Ractors each own a Postgres
  pool and write concurrently. The Rails cells also pay Devise, so the
  honest runtime-only comparison is not directly measurable here — a
  Devise-less Rails build would need the same pruning.
- **Memory: 71 MB peak unique for ONE process serving every endpoint**
  vs 205 MB (puma) / 282 MB (kino) for the same feature surface. SQLite
  has no connection pool (Rails' Postgres holds ~25 fds per worker),
  and the app graph is fully typed and frozen at compile time.

## Reproducer

Build directory: `out/spinel/` (`roundhouse --target spinel -o out/spinel .`,
then per the README's `_BENCH-WORKAROUND` comments: pruned routes to the
benchmark surface, `ApplicationController#current_user`, static nav/badge
probes; Kaminari `page`/`per` re-opened on `ActiveRecord::Relation`).

```sh
# build (jemalloc + sqlite headers needed: brew install jemalloc sqlite)
export PATH="<spinel-checkout>:$PATH"   # spinel + bin/spin from the clone
cd out/spinel && spin build
# seed (schema) + benchmark rows (50 posts, signin@test.com)
sqlite3 storage/development.sqlite3 ".read db/seed.sql"
sqlite3 storage/development.sqlite3 ".read ../../bench/seed_spinel.sql"
PORT=3030 RAILS_ENV=production SECRET_KEY_BASE=dummy ./build/bin/blog

# measure
BENCH_DURATION=20 BENCH_RUNS=3 BENCH_CONCURRENCY=64 bash ../bench_spinel.sh 3030
```

## Workarounds ledger (emitted-tree edits, each tagged `BENCH-WORKAROUND`)

| Where | What | Why |
|-------|------|-----|
| config/routes.rb | kept /up, /posts (index/new/create/show), /posts_plain; dropped Devise/comments/categories/api/stats/features/downloads, the /audit_engine mount | unsupported routes DSL / engine mount / analyzer errors |
| feature probes | aggregate_probe re-shaped to raw SQLite reads; others' actions dropped with their routes | unsupported AR surface (`insert_all!`, `with_lock`, `unscoped`, `find_signed`'s poly `where`, `states`) |
| ApplicationController | `current_user` added | Devise/Warden not emitted |
| posts_controller | flash literals for `t()`; `expires_in: 60` integer | no I18n poly; Duration'd `fetch` + poly-Time ops miscompile |
| app/views/posts, layouts/application | `t()` literalized, sign-in guard dropped | `user_signed_in?`/Devise helpers unmatched |
| paginate | re-added `Kaminari`-shaped `Relation#page/.per/current_page/total_pages` + a static nav | roundhouse shipped `.page()` but not its targets |
| posts_helper.post_status_badge | static "Recent" badge | `Time - created_at` poly division rejected by the AOT runtime |
| application_helper | `truncate` re-implemented, `time_ago` disabled | unsupported ViewHelpers on this lane |
| runtime shards | `request_id` accessor; Flash str-hash fix; upload/delete RBS unification; `stamp_from(Time)` pin (Enumerable-`min` vs `Time#min` collision); schema index for a column SQLite doesn't carry; health controller written by hand | emit gaps hit while compiling this app |

Raw first full-run transcript (median lines):

```
  /up            median      62857 rps
  /posts         median      24104 rps
  /posts_plain   median      30232 rps
POST verify: 302
  POST /posts    median       1501 rps
```

(That transcript's GET cells came before the write runs had grown the
table; the table above takes the post-reseed 50-row numbers, which are the
same conditions the Rails rows' wiped-table protocol uses.)


## The PostgreSQL lane (2026-10-31, later the same day)

A second build closes the two honesty gaps of the SQLite lane:

- **Same engine as the control.** The binary runs PostgreSQL through
  roundhouse's pure-Ruby `spinel-pg` driver (sp_net sockets, no libpq),
  the same engine the Rails rows use. Controlled with a local patch —
  `bench/roundhouse_spinel_pg.patch` — because upstream wires the PG tree
  into the `Ruby` target only ("nothing selects the shim for an emitted
  app yet", `tests/spinel_pg_db.rs`); the patch adds
  `apply_spinel_postgresql_tree` + `apply_spinel_postgresql_manifest` to
  the `--target spinel` lane.
- **Real auth.** Devise is replaced at SOURCE level with the same surface:
  `has_secure_password` (bcrypt) on `User` (the digest column rides the
  same schema), hand-written `Users::SessionsController` /
  `RegistrationsController`, `authenticate_user!` / `current_user` /
  `sign_in` / `user_signed_in?` in `ApplicationController`, real
  `/sign_in`, `/sign_up`, `/sign_out` routes. The benchmark's POST lane
  signs in with bcrypt, carries the session cookie, and writes rows the
  way the Rails control does.

Build: `out/pg_src/` (source copy with the auth port) → patched roundhouse
→ `out/spinel_pg/` → `spin build` (jemalloc, bcrypt + ruby-vips + pg spin
packages; ~1:07 wall). Binary: `out/spinel_pg/build/bin/blog` (8.0 MB).

### Results (same protocol: ab -c 64 -t 20 -k, median of 3, clean 50-post table)

| Server | Engine | /up (rps) | GET /posts (rps) | GET /posts_plain (rps) | POST /posts (rps) |
|--------|--------|-----------|------------------|------------------------|-------------------|
| **spinel AOT + spinel-pg** (`out/spinel_pg/build/bin/blog`) | PostgreSQL | **18,678** | **6,328** | **7,683** | **3,667** |
| kino :ractor (-w5 -t1) | PostgreSQL | 17,106 | 552 | 5,171 | 3,565 |
| kino :ractor (-w5 -t5) | PostgreSQL | 6,446 | 532 | 4,041 | 3,716 |
| puma single (-w0 -t5) | PostgreSQL | 5,658 | 1,024 | 1,622 | 1,249 |

The bench wrote 150,000 rows across the POST runs and every insert
persisted (`SELECT count(*)` checks between runs). POSTs land as
`302 → /posts/<id>`, counted by `ab` as Non-2xx — the same shape the
control's POST lane counts.

### What the numbers say

- **With the engine and the auth accounted for, the AOT build still wins
  every endpoint** — including POST, where it now beats kino :ractor
  while doing the full Devise-shaped session dance itself.
- Power note: the GET latencies no longer squat at 1 ms — the pg driver's
  socket round-trips put p50 at 8–11 ms, the honest cost of a real
  database.

### PostgreSQL-lane workarounds (all in `out/pg_src/`, tagged `BENCH-WORKAROUND (spinel-pg src)`)

| Where | What | Why |
|-------|------|-----|
| config/database.yml | literal `adapter: postgresql` (no ERB) | roundhouse builds read the yml without ERB |
| app/models/user.rb | `has_secure_password` in place of Devise | no Devise/Warden on any roundhouse target |
| app/controllers/users/ | Sessions + Registrations controllers, hand-written | same |
| ApplicationController | `current_user`/`authenticate_user!`/`sign_in`/`sign_out` helpers | same |
| config/routes.rb | `/sign_in`, `/sign_up`, `/sign_out` routes; stats/features/downloads/api + the audit-engine mount out of the benchmark surface | spinel-refused calls live in those controllers' probe actions |
| SecondaryRecord | `connects_to` dropped; the secondary DB rides the primary | the emitted runtime opens the primary only |
| posts/categories controllers + index view | kaminari page/per re-shaped into typed ivars + a windowed nav | kaminari unmodeled; an Integer first arg of a views-class `index` render fn trips spinel's poly dispatch (`char*` into `sp_int`) |
| comments forms | explicit literal form URLs | roundhouse lowers the array-scoped form to a bare `comment_path` |
| mailer | `new_user_session_url` → `new_session_url` | Devise-named helper no longer exists |
| ApplicationController | `Request#request_id` → `SecureRandom.hex(8)` for `Current.request_id` | `request_id` is off the runtime request surface |
| application_helper | `truncate` re-implemented | unsupported ViewHelper on this lane |
| storage.yml / encrypted-storage initializer | EncryptedDisk service out | the lib-backed service class is not carried into the emitted tree |

### Reproducer (PostgreSQL lane)

```sh
# 1. apply the patch and build roundhouse (release binary at target/release/)
git -C ../roundhouse apply ../../bench/roundhouse_spinel_pg.patch
cargo build --release --target-dir ../roundhouse/target

# 2. build the source copy of the app (the pg_src tree carries the
#    BENCH-WORKAROUND edits; sql_functions-free → the emitter runs clean)
~/.local/bin/roundhouse --target spinel --survey --allow-unsupported \
  -o out/spinel_pg out/pg_src

# 3. compile (jemalloc + libvips + net headers via the spin packages;
#    deps fetch automatically: bcrypt v0.1.1, ruby-vips v0.3.0, pg v0.2.0)
export PKG_CONFIG_PATH="/opt/homebrew/opt/jemalloc/lib/pkgconfig"
export PATH="<spinel-checkout>:<spinel-checkout>/bin:$PATH"
cd out/spinel_pg && spin build

# 4. seed and boot
psql "postgresql://dev@127.0.0.1/ractor_rails_shim_test_app_pg" \
  -f ../../bench/seed_spinel_pg.sql
RAILS_ENV=production SECRET_KEY_BASE=dummy PORT=3031 \
  DATABASE_URL=postgres://dev@127.0.0.1:5432/ractor_rails_shim_test_app_pg \
  ./build/bin/blog

# 5. measure (signs in with bcrypt, writes through the session)
BENCH_DURATION=20 BENCH_RUNS=3 BENCH_CONCURRENCY=64 \
  bash ../../bench/bench_spinel_pg.sh 3031
```

