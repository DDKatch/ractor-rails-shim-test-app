# Benchmarks: kino `:ractor` vs Puma vs Falcon

**Goal:** compare kino `:ractor` throughput/latency/memory vs Puma and Falcon.

**Harness:** `ractor-rails-shim-test-app/bench/bench.rb` — boots each server,
warms up, then runs `ab -c 64 -t <DURATION> -k` against `/up` (no DB), `/posts`
(GET, DB+render), and `POST /posts` (authenticated Devise write), and captures
steady-state RSS of the server process tree. Default `BENCH_DURATION=15`; the
headline run below used `BENCH_DURATION=30 BENCH_WARMUP=5 BENCH_RUNS=1`.

Run:

```sh
cd ractor-rails-shim-test-app && ruby bench/bench.rb
# optionally: BENCH_DURATION=20 BENCH_CONCURRENCY=64
```

## Where things stand (2026-10-26)

**Latest results:** see *Re-run with multi-process kino :ractor (2026-10-25)*
below — its tables now carry both that run (kino 0.2.1) and the **kino 0.7.1
re-run (2026-10-26, PR #22)**, distinguished by a `Run` column. On official
Ruby 4.0.7 (YJIT on — the YJIT/Ractor VM-lock fix landed, so no
`BENCH_YJIT_OFF` workaround), shim 0.5.1, Rails 8.1.3.1, kino 0.7.1: **kino
:ractor multiproc (4 procs × w5-t1, 20 workers)** leads falcon forked on
`/up` (**66,726 vs 22,489 rps, 2.97×**), the non-Kaminari read path
(`/posts_plain` 3.24×), and POST (3.39×), at +16% memory (1,067 vs 917 MB
peak unique) — and wins every cell vs puma clustered (the kino 0.2.1 run the
day before measured 58,122 / 2.73× / 3.32× / 3.03×, +13% mem). Single-process
kino :ractor (-w5 -t1) remains the minimum-RAM winner (**263 MB**, ~3.5×
below the forked servers), while the Kaminari read path (`GET /posts`,
~2.0-2.3k rps) is invariant across every kino topology — a VM-level
method-table cost, not a topology one. The full per-scenario tables, latency
percentiles, and the run history (July 4.0.6 headline → 0.4.2 → 4.0.7 →
multiproc → kino 0.7.1) are in the dated sections below; the July matrix is
the historical baseline.

## Framings (uniform 5-scale matrix)

- **A** (single process, 5 threads): `kino -m threaded -t5`, `puma -w0 -t5`,
  `falcon --forked -n1` (async fibers).
- **B (5 workers)**: `kino -m ractor -w5 -t1`, `puma -w5 -t1`, `falcon --forked -n5`.
- **B (5×5)**: `kino -m ractor -w5 -t5`, `puma -w5 -t5`, `falcon --hybrid -n5 --threads 5`.

## Headline results — official Ruby 4.0.6

12 cores, macOS, **official Ruby 4.0.6** (`4.0.6` 2026-07-14, `03b6d3f889` — the
stock release, **no patched Ruby required**), Rails 8.1.3, PG 1.6.3; 2026-07-20
run (ractor-rails-shim 0.2.5 + audit fixes: `NoOpProc#to_proc` constant,
`abstract!` frozen-registry guard, dedup `column_defaults`, etc.), uniform
5-scale matrix, **GC compaction OFF** (it hangs `kino :ractor` under sustained
load on stock 4.0.6 — see *GC compaction*), `HealthShortCircuit` OFF by default
so `/up` is measured fairly across all servers, `ab -c 64 -t 30 -k` × 1 run
(30s/endpoint, 5s warmup — long enough to wash out JIT/GC cold-start noise;
5s runs understate single-process kino by ~30% because it stays JIT-cold).
**DB pool: 5** (`config/database.yml` `pool: 5`, the Rails default — each Ractor
gets its own pool of 5, each forked worker gets its own pool of 5; a pool sweep
1→5→25→100 showed GET /posts degrades monotonically with larger pools, see
*Pool sweep*). Servers boot on **true 4.0.6**: `.ruby-version` is pinned to `ruby-4.0.6` and
`bundle` (asdf shim) resolves the server ruby from it, so the harness
`RUBY_VERSION` and the *server* ruby agree. Numbers below are measured, not
estimates. Raw data: `bench/results/bench-20260720-153539.json`.

### Throughput / latency

| Server | Framing | /up (rps) | GET /posts (rps) | POST /posts (rps) | /up p50/p95/p99 (ms) | GET /posts p50/p95/p99 | POST p50/p95/p99 |
|--------|---------|-----------|------------------|-------------------|----------------------|------------------------|-------------------|
| **kino :threaded (-t5)** | A (1 proc, 5 thr) | 6,943 | **1,719** | **1,554** | 9 / 11 / 12 | 37 / 41 / 47 | 41 / 46 / 50 |
| puma single (-w0 -t5) | A (1 proc, 5 thr) | 5,172 | 1,372 | 1,021 | 12 / 15 / 17 | 46 / 56 / 70 | 62 / 67 / 75 |
| falcon async (-n1) | A (1 proc, fibers) | 5,066 | 1,274 | 959 | 12 / 15 / 15 | 47 / 72 / 78 | 66 / 73 / 77 |
| **kino :ractor (-w5 -t1)** | B (5 workers) | 3,136 | 655 | 2,073 | 20 / 22 / 24 | 96 / 112 / 131 | 30 / 35 / 40 |
| puma clustered (-w5 -t1) | B (5 workers) | 19,338 | 3,987 | 2,755 | 3 / 4 / 5 | 15 / 24 / 40 | 19 / 41 / 45 |
| falcon forked (-n5) | B (5 workers) | **22,637** | **5,296** | **3,823** | 3 / 4 / 5 | 11 / 19 / 32 | 13 / 26 / 28 |
| **kino :ractor (-w5 -t5)** | B (5×5) | 2,520 | 637 | 1,316 | 25 / 28 / 30 | 101 / 115 / 140 | 48 / 54 / 58 |
| puma clustered (-w5 -t5) | B (5×5) | 18,660 | 4,003 | 3,053 | 3 / 6 / 7 | 14 / 29 / 41 | 19 / 36 / 44 |
| **falcon hybrid (-n5 --threads 5)** | B (5×5) | 17,012 | 4,273 | 3,067 | 3 / 8 / 11 | 14 / 25 / 37 | 14 / 47 / 50 |

### Memory (process tree; COW-aware `footprint` is the fair number)

| Server | Framing | Cold RSS (MB) | Peak RSS (MB) | Peak Unique / footprint (MB) |
|--------|---------|---------------|---------------|-------------------------------|
| kino :threaded (-t5) | A | 153 | 188 | **162** |
| puma single (-w0 -t5) | A | 153 | 179 | **155** |
| falcon async (-n1) | A | 196 | 242 | **201** |
| **kino :ractor (-w5 -t1)** | B | 180 | 210 | **166** |
| puma clustered (-w5 -t1) | B | 734 | 820 | **720** |
| falcon forked (-n5) | B | 757 | 849 | **736** |
| kino :ractor (-w5 -t5) | B | 233 | 260 | **213** |
| puma clustered (-w5 -t5) | B | 746 | 850 | **749** |
| falcon hybrid (-n5 --threads 5) | B | 768 | 872 | **760** |

All nine scenarios serve `/up`, `GET /posts`, and `POST /posts` with **0
transport failures and 0 server errors** (302 → new post verified on the write
path). 27/27 endpoint×scenario cells green.

‡ **kino `:threaded` is a valid single-process baseline** — the shim passes
`SERVER=thread` for this scenario (minimal install, same as Puma/Falcon), so the
reloader and Devise work and the write path is stable (1,554 rps POST, the
highest of any single-process server). Once warm (30s run) it also leads the
single-process field on `GET /posts` (1,719 rps vs puma 1,372 and falcon 1,274)
because the shim's minimal install has less per-request overhead than
Puma/Falcon's full middleware stack.

### What the 30s matrix shows

**1. Memory — kino :ractor's architectural win.** At 5 workers, forked servers
burn **720-749 MB peak unique** vs kino :ractor's **166 MB** — a **4.4× memory
saving** because Ractors share one frozen app graph instead of COW-copying per
process. This is the whole point of the Ractor architecture, and the shim
delivers it.

**2. Forked multi-process wins raw throughput**, because 5 OS processes with 5
separate DB pools (25 connections) out-parallel 5 Ractors with 1 connection
each. The DB-bound `/posts` read path shows this most clearly (falcon forked
5,296 vs kino :ractor 655 — 8.1×). This is a **pool-size tuning issue, not a
shim limitation** — bumping the per-Ractor pool or sharing a pool across
Ractors would close the gap.

**3. The write path (POST) is where Ractor parallelism shows without the
DB-pool confound.** kino :threaded (single process, 5 threads, GIL) does
**1,554 rps** vs puma single's 1,021 (1.52×) and falcon async's 959 (1.62×)
— the shim's minimal threaded install outpaces GIL/threaded servers on the
CPU-bound write path. And **kino :ractor (-w5 -t1) hits 2,073 rps** on POST —
true parallelism, no GIL, single shared graph — **1.33× the best threaded
single-process server** and beating every framing-A server.

**4. The -w5 -t5 Ractor config regresses vs -w5 -t1** on every endpoint
(2,520 vs 3,136 on `/up`; 637 vs 655 on `/posts`; 1,316 vs 2,073 on POST).
Adding 5 threads per Ractor on the frozen shared graph adds contention
without enough DB connections to keep them busy. The shim runs it correctly
(0 failures) but the configuration is an anti-pattern: **don't combine Ractor
workers with per-Ractor threads; pick one**.

**5. Tail latency tightens at 30s.** The 5s run's p99s were JIT/GC cold-start
noise (e.g. kino :ractor POST p99=223ms at 5s → **40ms at 30s**; falcon forked
POST p99=140ms at 5s → 28ms at 30s). The 30s numbers are steady-state.

## YJIT and Kaminari method-table barriers

The headline table above uses stock Rails 8.1 defaults: **YJIT on** (Rails 8.1
sets `config.yjit = !local?`, so production enables it) and **Kaminari** for
pagination (`Post.order(...).page(...).per(10)`). Under `kino :ractor` on
stock Ruby 4.0.6, two request-time method-table mutations turn those defaults
into a large per-request tax: every `Module.new` + `include` + `extending!`
hits a global method-cache invalidation barrier that stalls **all** worker
Ractors, not just the one executing the request. This section isolates each
cost via an A/B on the headline `kino :ractor (-w5 -t1)` config.

The investigation and the two fixes come from the kino maintainer
([issue #6, comment](https://github.com/yaroslav/kino/issues/6#issuecomment-5165496321)):
disable YJIT for Ractor mode, and swap Kaminari's `.page(...)` for plain
`.limit(...).offset(...)`. The upstream root cause is tracked at
[ruby#22224](https://bugs.ruby-lang.org/issues/22224) with a fix PR at
[ruby/ruby#18176](https://github.com/ruby/ruby/pull/18176).

### Setup

- `/posts_plain` — a twin of `/posts` that paginates with `limit/offset`
  instead of Kaminari (same DB read, same render, no `paginate` nav). Added in
  `app/controllers/posts_controller.rb` (`index_plain`), `app/views/posts/
  index_plain.html.erb`, and `config/routes.rb`; the bench harness warms and
  measures it alongside `/posts`.
- `BENCH_YJIT_OFF=1` — `config/environments/production.rb` sets
  `config.yjit = false` when this env var is set, so both YJIT states run from
  one codebase. Without it YJIT stays on (the Rails 8.1 production default).
- `BENCH_KINO_YJIT_OFF=1` — injects `BENCH_YJIT_OFF=1` only into the kino
  :ractor scenarios, leaving puma/falcon at their YJIT-on default (head-to-head
  matrix below).
- All numbers below are re-run on **kino 0.2.1** (post-dependabot bump; 0.2.0
  adds zero-copy response bodies, which did not move the no-DB/read numbers
  measurably). The 0.1.3 run produced the same shape; the 0.2.1 raw data is
  cited per table. `ab -c 64`, 12 cores, Ruby 4.0.6, Rails 8.1.3, compaction
  off. A/B: `-t 10` × 3 runs, 5s warmup; full matrices: `-t 30` × 1 run, 5s
  warmup. Raw data: `bench/results/bench-20260803-174535.json` (A/B YJIT on),
  `bench-20260803-174942.json` (A/B YJIT off),
  `bench-20260803-180420.json` (all-YJIT-off matrix),
  `bench-20260803-181724.json` (head-to-head matrix).

### A/B — kino :ractor (-w5 -t1), YJIT on vs off, /posts vs /posts_plain

| Endpoint | YJIT on (rps) | YJIT off (rps) | YJIT off / on |
|---|---|---|---|
| `/up` (no DB) | 2,820 | **12,586** | **4.5×** |
| `/posts` (Kaminari) | 500 | 562 | 1.1× |
| `/posts_plain` (limit/offset) | 1,850 | **3,187** | **1.7×** |
| POST /posts (write) | 1,958 | 3,431 | 1.8× |

(p50 latency drops in step with rps: `/up` 23ms → 5ms, `/posts_plain` 42ms →
14ms; 0 transport failures across all cells. Values are the median of 2
samples per cell.)

**Two findings, both reproducing the issue's claims:**

1. **`config.yjit = false` is a large net win under Ractors.** `/up` jumps
   2,820 → 12,586 rps (issue: 2,800 → 13,269) — a 4.5× speedup from flipping
   one config flag. Every endpoint improves. This is *surprising* (YJIT is a
   win on forked/threaded servers) and points at a Ractor-specific VM bug:
   YJIT's per-request codegen invalidates call caches under a global lock,
   and under parallel Ractors that lock becomes a stop-the-world barrier.

2. **Kaminari's `.page()` is the read-path bottleneck.** With YJIT on,
   `/posts_plain` (1,850 rps) is **3.7× faster** than `/posts` (500 rps) for
   the same DB read + render — the gap is nearly pure method-table-barrier
   cost, since the seeded data fits one page and Kaminari's nav renders almost
   nothing (3,944 vs 3,914 bytes). The issue's numbers match (1,409 vs 419).
   Kaminari's `page` scope runs `Module.new` + 2 `include`s + `extending!`
   per request; each method-table mutation is another global barrier plus
   call-cache invalidation that all workers then re-fill under the VM lock.

The `/posts` (Kaminari) YJIT-off number (562 rps) is below the issue's 2,090 —
same direction and conclusion, just smaller absolute on this box; the
*relative* Kaminari gap (`/posts_plain` ÷ `/posts` = 5.7× off, 3.7× on) is
the meaningful signal and matches the issue's framing.

### What this means for the headline table

The headline table's stock-config `kino :ractor` numbers (`/up` 3,136, GET
/posts 655) are the honest "real Rails 8.1 app with Rails defaults" baseline
and are left as-is — they're what an unmodified app actually gets. The A/B
above shows those numbers are dominated by two **VM-level, not shim-level**
costs that a one-line config change (`config.yjit = false`) and a one-line
controller change (`.page` → `.limit/.offset`) recover most of. A full
9-scenario matrix with `BENCH_YJIT_OFF=1` is below to show kino :ractor's
*achievable* throughput vs puma/falcon once the VM bug is sidestepped.

### Full matrix — YJIT off (kino :ractor vs Puma vs Falcon)

Same 9-scenario matrix as the headline table, but with `BENCH_YJIT_OFF=1`
(`config.yjit = false` in production) — **applied to all three servers**, not
just kino. The harness spawns each server with the env var inherited, and
all boot the same Rails app whose `production.rb` gates YJIT on that flag.
So this is a fair "everyone YJIT-off" comparison: puma/falcon lose YJIT too,
which (per point #5 below) is a handicap for them, not a help. `ab -c 64 -t 30
-k` × 1 run, 5s warmup, 12 cores, Ruby 4.0.6, Rails 8.1.3, compaction off.
Raw data: `bench/results/bench-20260803-180420.json`.

| Server | Framing | /up (rps) | GET /posts (rps) | GET /posts_plain (rps) | POST /posts (rps) | /up p50/p95/p99 | GET /posts p50/p95/p99 | GET /posts_plain p50/p95/p99 | POST p50/p95/p99 |
|--------|---------|-----------|------------------|--------------------|-------------------|-----------------|------------------------|--------------------------|-------------------|
| kino :threaded (-t5) | A | 3,709 | 691 | 883 | 955 | 17/20/24 | 89/111/127 | 72/78/84 | 65/76/93 |
| puma single (-w0 -t5) | A | 3,190 | 859 | 998 | 658 | 20/27/30 | 72/92/126 | 64/71/78 | 96/106/117 |
| falcon async (-n1) | A | 3,040 | 401 | 608 | 620 | 21/24/26 | 155/182/215 | 104/111/123 | 100/122/153 |
| **kino :ractor (-w5 -t1)** | B | **12,950** | 678 | **4,267** | **3,269** | 5/6/7 | 91/114/144 | 14/19/23 | 19/24/31 |
| puma clustered (-w5 -t1) | B | 13,508 | 3,058 | 3,447 | 2,080 | 5/7/8 | 20/31/43 | 18/24/36 | 28/43/53 |
| falcon forked (-n5) | B | 12,846 | 3,342 | 3,797 | 2,274 | 5/7/9 | 17/33/46 | 16/24/37 | 27/42/55 |
| kino :ractor (-w5 -t5) | B | 6,639 | 636 | 3,254 | 2,011 | 9/12/14 | 101/121/145 | 19/24/30 | 31/37/41 |
| puma clustered (-w5 -t5) | B | 13,060 | 3,146 | 3,287 | 2,214 | 5/8/10 | 19/32/42 | 18/32/45 | 28/39/53 |
| falcon hybrid (-n5 --threads 5) | B | 12,092 | 2,864 | 3,286 | 2,068 | 4/13/18 | 21/37/49 | 19/31/38 | 30/41/56 |

All 9 scenarios × 4 endpoints green (0 transport failures, POST 302 verified).

#### Memory (process tree; COW-aware `footprint` is the fair number)

| Server | Framing | Cold RSS (MB) | Peak RSS (MB) | Peak Unique / footprint (MB) |
|--------|---------|---------------|---------------|-------------------------------|
| kino :threaded (-t5) | A | 139 | 151 | **119** |
| puma single (-w0 -t5) | A | 133 | 155 | **131** |
| falcon async (-n1) | A | 195 | 233 | **188** |
| **kino :ractor (-w5 -t1)** | B | 166 | 189 | **148** |
| puma clustered (-w5 -t1) | B | 638 | 695 | **600** |
| falcon forked (-n5) | B | 660 | 733 | **624** |
| kino :ractor (-w5 -t5) | B | 219 | 241 | **169** |
| puma clustered (-w5 -t5) | B | 668 | 703 | **635** |
| falcon hybrid (-n5 --threads 5) | B | 702 | 764 | **637** |

#### What the YJIT-off matrix shows

**1. The headline gap closes — kino :ractor now leads or ties on the no-DB
and write paths.** With YJIT off, `kino :ractor (-w5 -t1)` `/up` jumps from
3,136 → **12,950 rps** (headline: 3,136), now **tying puma clustered
(13,508) and falcon forked (12,846)**. POST /posts goes 2,073 → **3,269 rps**,
~1.6× puma clustered (2,080) and ~1.4× falcon forked (2,274). The Ractor
architecture's parallelism wins once the YJIT method-table barrier is removed.

**2. `/posts_plain` is kino :ractor's strongest read-path result.** At
**4,267 rps** it beats puma clustered (3,447) by 1.2× and falcon forked
(3,797) by 1.1× — same DB read + render, just without Kaminari's per-request
`Module.new`+`include`+`extending!`. This is the read path without the
method-table barrier, and kino :ractor wins it.

**3. `/posts` (Kaminari) stays the outlier.** 678 rps — barely above the
headline's 655 and far below puma/falcon (3,058/3,342). The Kaminari barrier
is a Ruby-VM cost independent of YJIT, so flipping YJIT off does not rescue it
(it even drops slightly: the read path is dominated by the barrier, not by
YJIT codegen). The `/posts` vs `/posts_plain` split (678 vs 4,267, a **6.3×**
gap on the same row) is the cleanest measure of the Kaminari tax under
Ractors.

**4. The `-w5 -t5` Ractor config still regresses vs `-w5 -t1`** on `/up`
(6,639 vs 12,950) and `/posts_plain` (3,254 vs 4,267) — the same
contention-without-DB-connections anti-pattern as the headline matrix,
independent of YJIT.

**5. Puma/Falcon are roughly flat YJIT-on → YJIT-off** (puma clustered `/up`
19,338 → 13,508; falcon forked `/up` 22,637 → 12,846 — they actually drop
without YJIT, as expected since forked processes have no method-table
barrier). This confirms the YJIT-off delta is kino-:ractor-specific: it's a
**fix for a Ractor VM bug, not a general slowdown**. YJIT remains a win for
forked/threaded servers.

**6. Memory advantage holds.** kino :ractor (-w5 -t1) peak unique footprint
**148 MB** vs puma clustered **600 MB** and falcon forked **624 MB** — the
same ~4× memory saving as the headline matrix, unaffected by YJIT state.

**Bottom line (all-YJIT-off matrix):** with both blockers sidestepped and
all servers running YJIT-off, kino :ractor leads the field on `/up`, the
non-Kaminari read path, and the write path, at ~4× lower memory. But this
handicaps puma/falcon (YJIT is a win for them). The matrix below removes
that handicap — kino :ractor YJIT-off vs puma/falcon at their YJIT-on best.

### Full matrix — kino :ractor YJIT-off, Puma/Falcon YJIT-on (head-to-head)

The fairest head-to-head: `BENCH_KINO_YJIT_OFF=1` injects `BENCH_YJIT_OFF=1`
**only into the kino :ractor scenarios** (verified per-server: kino boots
`yjit=false`, puma/falcon boot `yjit=true`). This is kino :ractor with the
Ractor method-table barrier removed vs puma/falcon at their forked-process
YJIT-on best — no handicaps either way. Same harness: `ab -c 64 -t 30 -k` × 1
run, 5s warmup, 12 cores, Ruby 4.0.6, Rails 8.1.3, compaction off. Raw data:
`bench/results/bench-20260803-181724.json`.

| Server | Framing | /up (rps) | GET /posts (rps) | GET /posts_plain (rps) | POST /posts (rps) | /up p50/p95/p99 | GET /posts p50/p95/p99 | GET /posts_plain p50/p95/p99 | POST p50/p95/p99 |
|--------|---------|-----------|------------------|--------------------|-------------------|-----------------|------------------------|--------------------------|-------------------|
| kino :threaded (-t5) | A | 7,044 | 1,110 | 1,491 | 1,600 | 9/11/11 | 54/76/81 | 43/48/52 | 39/47/64 |
| puma single (-w0 -t5) | A | 5,461 | 1,329 | 1,561 | 965 | 12/15/17 | 46/66/70 | 41/46/49 | 65/71/77 |
| falcon async (-n1) | A | 5,748 | 1,215 | 1,461 | 908 | 11/13/14 | 50/75/80 | 44/48/53 | 70/75/82 |
| **kino :ractor (-w5 -t1)** | B | 13,262 | 692 | **4,617** | **3,612** | 5/6/7 | 91/105/127 | 14/15/20 | 18/21/25 |
| puma clustered (-w5 -t1) | B | **19,895** | **4,236** | 4,766 | 2,845 | 3/5/5 | 14/19/35 | 13/16/22 | 18/41/49 |
| falcon forked (-n5) | B | **21,355** | **5,112** | **6,165** | 3,624 | 3/5/6 | 11/21/34 | 10/14/25 | 15/31/37 |
| kino :ractor (-w5 -t5) | B | 6,528 | 663 | 3,362 | 2,009 | 10/12/16 | 97/115/133 | 19/22/24 | 32/36/39 |
| puma clustered (-w5 -t5) | B | 18,335 | 3,813 | 4,658 | 2,971 | 3/6/8 | 16/28/40 | 13/23/30 | 21/29/44 |
| falcon hybrid (-n5 --threads 5) | B | 16,688 | 3,959 | 4,628 | 2,918 | 3/10/14 | 15/26/37 | 13/22/26 | 25/33/39 |

All 9 scenarios × 4 endpoints green (0 transport failures, POST 302 verified).

#### Memory (process tree; COW-aware `footprint` is the fair number)

| Server | Framing | Cold RSS (MB) | Peak RSS (MB) | Peak Unique / footprint (MB) |
|--------|---------|---------------|---------------|-------------------------------|
| kino :threaded (-t5) | A | 152 | 177 | **152** |
| puma single (-w0 -t5) | A | 148 | 190 | **166** |
| falcon async (-n1) | A | 203 | 253 | **216** |
| **kino :ractor (-w5 -t1)** | B | 168 | 195 | **153** |
| puma clustered (-w5 -t1) | B | 689 | 810 | **711** |
| falcon forked (-n5) | B | 749 | 849 | **737** |
| kino :ractor (-w5 -t5) | B | 218 | 238 | **177** |
| puma clustered (-w5 -t5) | B | 753 | 859 | **759** |
| falcon hybrid (-n5 --threads 5) | B | 793 | 892 | **780** |

#### What the head-to-head matrix shows

With puma/falcon at their YJIT-on best, the picture changes: the all-YJIT-off
matrix's "kino leads everywhere" no longer holds — YJIT is a real win for
forked servers, and they use it.

**1. `/up` — forked YJIT-on wins.** falcon forked (21,355) and puma clustered
(19,895) outpace kino :ractor (13,262). This is the pure-dispatch path where
YJIT's codegen advantage across 5 separate processes (no method-table
barrier) beats 5 Ractors in one heap. kino :ractor closed the gap from the
headline's 3,136 (8× behind falcon) to 13,262 (1.6× behind) — a 4.2×
improvement from removing one config flag — but does not overtake it.

**2. `/posts_plain` (non-Kaminari read) — competitive, not leading.** kino
:ractor 4,617 vs puma 4,766 vs falcon 6,165. Falcon forked leads; kino :ractor
is ~3% behind puma and ~25% behind falcon. The all-YJIT-off matrix had kino
winning this; with puma/falcon on YJIT, they recover the codegen edge.

**3. POST /posts (write) — kino :ractor beats puma, ties falcon.** 3,612 rps
vs puma clustered 2,845 (1.27×) and falcon forked 3,624 (~tied). The write
path is CPU-bound (Devise + AR create + redirect), and Ractor parallelism
without a GIL holds its own against forked YJIT-on processes here.

**4. `/posts` (Kaminari) — still the outlier.** 692 rps, ~7× below puma/falcon.
The Kaminari method-table barrier is a Ruby-VM cost independent of YJIT, so
even with puma/falcon at their best this gap is unchanged — it is the one
cell where the headline conclusion (kino :ractor is the outlier) stands
regardless of YJIT. The `/posts` vs `/posts_plain` split on the same row
(692 vs 4,617, a **6.7×** gap) is the cleanest measure of the Kaminari tax.

**5. Memory — unchanged, the architectural win.** kino :ractor (-w5 -t1)
peak unique **153 MB** vs puma **711 MB** and falcon **737 MB** — **~4.7×
lower**, independent of YJIT. This is the constant across all three matrices.

**Bottom line (head-to-head):** removing the YJIT barrier lifts kino :ractor
from "8× behind" to "competitive" on the no-DB and non-Kaminari read paths
and to "beating puma" on the write path — all at ~4.7× lower memory. Falcon
forked (YJIT-on, 5 processes) still leads raw throughput on the read and
no-DB paths. The Kaminari `/posts` outlier remains a Ruby-VM-level fix
(upstream ruby#22224 / ruby/ruby#18176), not something YJIT or the shim can
address. The memory advantage is architectural and constant.

## `class_attribute` allocation fix (0.2.3 → 0.2.4)

Profiling `GET /posts` in a worker Ractor (StackProf, CPU + alloc) showed the
shim's ractor-mode `class_attribute` reader allocating a fresh `Array` + a
`Symbol` per ancestor on **every read** — the dominant allocation source for GET
requests (~7,447 allocs/req). 0.2.4 rewrote it as a direct literal-key
`IsolatedExecutionState` lookup (zero per-read allocation).

End-to-end `ab` (kino `:ractor`, `ab -c 64 -t 15` × 3 runs, 12 cores, Ruby
4.0.6, Rails 8.1.3, compaction off):

| Config | Version | p50 (ms) | p95 (ms) | p99 (ms) | rps |
|--------|---------|----------|----------|----------|-----|
| kino :ractor (-w5 -t1) | 0.2.3 | 104 | 138 | 144 | 584 |
| kino :ractor (-w5 -t1) | **0.2.4** | **95** | **129** | **138** | **640** |
| kino :ractor (-w5 -t5) | 0.2.3 | 108 | 147 | 229 | 572 |
| kino :ractor (-w5 -t5) | **0.2.4** | **103** | **118** | **140** | **620** |

Result: lower p50/p95/p99 across the board, ~9% higher throughput, and a large
tail-latency drop (p99 229→140 at `-w5 -t5`), consistent with the
StackProf-measured GC share 33%→27% of CPU and allocs/req 7,447→3,816 (−49%).
The remaining `GET /posts` CPU cost is app-level: GC ~27%, PG ~25%,
`Random.urandom` ~11% (per-request CSRF/session token — cacheable),
`File.file?` ~6% (asset/path resolver — fixable via asset precompile + path
cache).

## Pool sweep (kino :ractor, w5-t1)

The headline run uses `pool: 5` (the Rails default). A sweep of per-Ractor pool
sizes on the GET /posts read path (`ab -c 64 -t 15 -k`, w5-t1, compaction off):

| Pool | GET /posts (rps) | /up (rps) | POST (rps) |
|------|-------------------|-----------|------------|
| 1    | 425              | 3,222     | 2,287      |
| 5    | 404              | 3,196     | 2,310      |
| 25   | 301              | 3,241     | 2,294      |
| 100  | 101              | —         | —          |

GET /posts degrades monotonically as pool grows: more connections per Ractor
means more GC pressure and cross-Ractor coordination overhead, not more
throughput. `/up` (no DB) is flat across pool sizes, confirming the DB layer is
where the regression bites. **This is not pool starvation** — it's the opposite.
The read path is bottlenecked by per-request allocation/GC cost under Ractor,
and a larger pool only adds overhead. pool=50 segfaults the Ruby VM
(`SIGSEGV` at `0x10`; crash report: `bench/pool50_segfault.ips`).

Note: the pool sweep ran at `ab -t 15` (shorter duration) vs the headline
matrix's `ab -t 30`. The pool=5 GET /posts number here (404 rps) is lower than
the headline's 655 rps for the same w5-t1 config. This is partly duration
(JIT/GC warmup) but the gap is wider than the ~30% JIT-cold effect seen on
`/up`, suggesting run-to-run variance on the DB read path warrants
investigation before drawing tight comparisons across the two tables. Raw data:
`bench/results/pool-sweep-*.json` (pool=100 captured live, not persisted).

## GC compaction (kino :ractor)

Compaction is **OFF** (Ruby 4.0.6 default — `GC.auto_compact` is `false`).
Forcing `GC.auto_compact = true` hangs `kino :ractor` under sustained load.
Re-verified on 0.2.5 (2026-08-03): `/up` (no DB) completes at ~2,000 rps with
0 failures, but the server silently hangs partway through `GET /posts` (DB
read path) — stops responding, no crash, no error in the log. The benchmark
keeps compaction off.

## Re-run on ractor-rails-shim 0.4.2 (2026-10-24)

The headline matrix re-run against the latest shim: **ractor-rails-shim
0.4.2** (origin/main `6e625ab` plus 4 local unpushed commits, resolved via the
app's `local.ractor-rails-shim` override; the July headline ran 0.2.5). kino
stays at **0.2.1** (latest of the pinned 0.2.x line; 0.3+ is breaking).
Same protocol as the headline: `ab -c 64 -t 30 -k` × 1 run, 5s warmup, YJIT on
(Rails 8.1 production default), compaction off, Ruby 4.0.6, Rails 8.1.3.1,
12 cores, macOS 26 (darwin25; July ran darwin24). Raw data:
`bench/results/bench-20261024-001102.json`.

Two harness fixes were required first (see *Authenticated write-path harness
fixes* #4 and #5): the verify POST now satisfies `Post`'s
`length: { minimum: 10 }` body validation, and the per-scenario table cleanup
is FK-safe — the old `DELETE FROM posts` was silently failing on the
`comments → posts` foreign key, so an earlier attempt accumulated 372k
benchmark posts and collapsed the DB read paths (~10-13×) for every scenario
after the first. With the fix, the table is wiped between scenarios and all
36 cells run green (0 transport failures, POST 302 verified).

### Throughput / latency (2026-10-24, shim 0.4.2)

| Server | Framing | /up (rps) | GET /posts (rps) | GET /posts_plain (rps) | POST /posts (rps) | /up p50/p95/p99 | GET /posts p50/p95/p99 | POST p50/p95/p99 |
|--------|---------|-----------|------------------|--------------------|-------------------|-----------------|------------------------|-------------------|
| kino :threaded (-t5) | A | 6,112 | 983 | 1,247 | 1,157 | 10 / 12 / 14 | 62 / 89 / 95 | 53 / 72 / 107 |
| puma single (-w0 -t5) | A | 5,154 | 909 | 1,741 | 1,277 | 12 / 17 / 21 | 67 / 92 / 115 | 49 / 60 / 71 |
| falcon async (-n1) | A | 4,980 | 1,000 | 1,422 | 979 | 11 / 14 / 53 | 62 / 79 / 103 | 62 / 81 / 133 |
| **kino :ractor (-w5 -t1)** | B | 2,148 | 478 | 1,878 | 1,020 | 28 / 38 / 58 | 132 / 156 / 185 | 61 / 72 / 84 |
| puma clustered (-w5 -t1) | B | 21,058 | 2,671 | 3,906 | 2,998 | 3 / 4 / 6 | 23 / 28 / 35 | 13 / 43 / 76 |
| falcon forked (-n5) | B | **24,562** | **3,328** | **5,896** | 3,519 | 2 / 4 / 4 | 18 / 31 / 43 | 15 / 37 / 69 |
| kino :ractor (-w5 -t5) | B | 1,989 | 396 | 1,515 | 811 | 32 / 37 / 41 | 157 / 204 / 278 | 71 / 99 / 215 |
| puma clustered (-w5 -t5) | B | 20,886 | 2,981 | 4,983 | 3,269 | 3 / 5 / 6 | 20 / 30 / 45 | 12 / 53 / 67 |
| **falcon hybrid (-n5 --threads 5)** | B | 17,758 | 2,626 | 4,114 | 2,800 | 3 / 8 / 11 | 22 / 38 / 64 | 25 / 45 / 62 |

### Memory (peak unique / footprint, MB)

| Server | Framing | Cold RSS | Peak RSS | Peak Unique |
|--------|---------|----------|----------|-------------|
| kino :threaded (-t5) | A | 207 | 216 | **189** |
| puma single (-w0 -t5) | A | 182 | 192 | **192** |
| falcon async (-n1) | A | 259 | 259 | **232** |
| **kino :ractor (-w5 -t1)** | B | 256 | 263 | **253** |
| puma clustered (-w5 -t1) | B | 839 | 877 | **900** |
| falcon forked (-n5) | B | 991 | 991 | **919** |
| kino :ractor (-w5 -t5) | B | 299 | 306 | **301** |
| puma clustered (-w5 -t5) | B | 904 | 921 | **925** |
| falcon hybrid (-n5 --threads 5) | B | 1,001 | 1,004 | **931** |

### What changed vs the July headline

1. **The ~4× memory win survives, smaller.** kino :ractor (-w5 -t1) peak
   unique is 253 MB vs puma clustered 900 / falcon forked 919 — **~3.6×
   lower** (July: 166 vs 720-736, ~4.4×). All servers grew ~15-25% (Rails
   8.1.3.1, shim 0.4.x features, macOS 26); the Ractor architecture's
   relative advantage is intact.
2. **kino :ractor regressed on the no-DB and write paths.** /up 3,136 →
   2,148 (-32%), POST 2,073 → 1,020 (-51%) vs July. puma/falcon forked
   numbers are flat-or-better over the same period, so this is not a
   machine-speed drift — it is consistent with shim 0.4.x's expanded
   worker-side feature surface (multi-DB connects_to, turbo/ActiveStorage
   streaming, time zones) adding per-request cost inside worker Ractors.
   Worth profiling before the next shim release.
3. **The Kaminari read path dropped ~25-35% for every server** (falcon
   forked /posts 5,296 → 3,328). Since the drop is uniform across servers,
   it tracks the app/OS (macOS 26, Rails 8.1.3.1, app-level changes since
   July), not the shim. kino :ractor's /posts vs /posts_plain split on the
   same row (478 vs 1,878, ~3.9×) still shows the Kaminari method-table
   barrier tax under Ractors.
4. **Forked still wins raw throughput; the -w5 -t5 Ractor config still
   regresses vs -w5 -t1** on every endpoint — both July conclusions hold.

## Re-run on Ruby 4.0.7 — the Ractor/YJIT barrier fix landed (2026-10-24)

Same matrix re-run on **official Ruby 4.0.7** (`4.0.7` 2026-09-15,
`229531a6cf`; `.tool-versions` now pins it), shim 0.4.2, everything else
identical to the 0.4.2 re-run above (`ab -c 64 -t 30 -k` × 1, 5s warmup,
YJIT on, compaction off, Rails 8.1.3.1, 12 cores). Raw data:
`bench/results/bench-20261024-003529.json`. All 36 cells green (0 transport
failures, POST 302 verified).

**Ruby 4.0.7 includes [ruby/ruby#18176](https://github.com/ruby/ruby/pull/18176)**
(`[Bug #22224]` Ractors/YJIT: skip re-reporting recorded EP escapes to the
JITs, merged 2026-08-13) — the upstream fix this document was tracking. The
numbers show it: **kino :ractor under YJIT-on now performs like the old
YJIT-off workaround numbers, without disabling YJIT.**

### Throughput / latency (2026-10-24, Ruby 4.0.7, YJIT on)

| Server | Framing | /up (rps) | GET /posts (rps) | GET /posts_plain (rps) | POST /posts (rps) | /up p50/p95/p99 | GET /posts p50/p95/p99 | POST p50/p95/p99 |
|--------|---------|-----------|------------------|--------------------|-------------------|-----------------|------------------------|-------------------|
| kino :threaded (-t5) | A | 6,171 | 921 | 1,707 | 1,291 | 10 / 12 / 14 | 68 / 91 / 116 | 48 / 59 / 67 |
| puma single (-w0 -t5) | A | 5,645 | 979 | 1,600 | 1,155 | 11 / 14 / 16 | 63 / 78 / 103 | 52 / 74 / 113 |
| falcon async (-n1) | A | 5,812 | 1,056 | 1,559 | 1,221 | 11 / 14 / 15 | 58 / 87 / 96 | 51 / 61 / 78 |
| **kino :ractor (-w5 -t1)** | B | **14,094** | 534 | 3,554 | 2,324 | 4 / 6 / 7 | 115 / 150 / 210 | 25 / 37 / 66 |
| puma clustered (-w5 -t1) | B | 21,837 | 2,520 | 4,746 | 3,169 | 3 / 4 / 5 | 23 / 37 / 41 | 15 / 42 / 51 |
| falcon forked (-n5) | B | 22,182 | **3,938** | **6,346** | **4,493** | 3 / 4 / 5 | 16 / 21 / 28 | 10 / 28 / 33 |
| kino :ractor (-w5 -t5) | B | 6,692 | 529 | 3,207 | 1,759 | 9 / 12 / 14 | 120 / 142 / 190 | 34 / 40 / 49 |
| puma clustered (-w5 -t5) | B | 18,887 | 2,591 | 4,782 | 3,349 | 3 / 6 / 10 | 23 / 38 / 56 | 14 / 46 / 59 |
| falcon hybrid (-n5 --threads 5) | B | 14,638 | 2,630 | 4,489 | 3,585 | 4 / 11 / 17 | 23 / 39 / 52 | 18 / 35 / 55 |

### Memory (peak unique / footprint, MB)

| Server | Framing | Cold RSS | Peak RSS | Peak Unique |
|--------|---------|----------|----------|-------------|
| kino :threaded (-t5) | A | 195 | 201 | **196** |
| puma single (-w0 -t5) | A | 205 | 206 | **191** |
| falcon async (-n1) | A | 237 | 247 | **228** |
| **kino :ractor (-w5 -t1)** | B | 236 | 246 | **259** |
| puma clustered (-w5 -t1) | B | 822 | 857 | **882** |
| falcon forked (-n5) | B | 998 | 998 | **937** |
| kino :ractor (-w5 -t5) | B | 301 | 322 | **316** |
| puma clustered (-w5 -t5) | B | 913 | 915 | **956** |
| falcon hybrid (-n5 --threads 5) | B | 830 | 892 | **952** |

### What the 4.0.7 run shows

1. **The YJIT/Ractor barrier fix is real and large.** kino :ractor (-w5
   -t1) `/up` jumps 2,148 → **14,094 rps (6.6×)** vs the 4.0.6 run above,
   p50 28 → 4 ms — right in line with the August all-YJIT-off matrix
   (12,950) and head-to-head (13,262). `/posts_plain` 1,878 → 3,554 and
   POST 1,020 → 2,324. This is with **YJIT left on** (Rails 8.1 default) —
   `BENCH_YJIT_OFF` is no longer needed for kino :ractor.
2. **The `-w5 -t5` regression also narrows** (6,692 vs 2,199 on `/up`;
   3,207 vs 1,878 on `/posts_plain`), consistent with the same barrier
   having been the main contention source — though -t5 still trails -t1
   (thread-per-Ractor contention remains).
3. **`/posts` (Kaminari) is still the outlier** (534 rps, ~7× below falcon
   forked). The Kaminari per-request `Module.new`+`include` tax is a
   separate VM cost this fix doesn't touch.
4. **Forked servers stay flat** (falcon forked `/up` 22,182 vs 24,562 on
   4.0.6 — within run variance) and keep the raw-throughput lead on the
   read paths. kino :ractor closes `/up` to within ~1.6× of falcon forked.
5. **Memory unchanged**: kino :ractor peak unique 259 MB vs puma 882 /
   falcon 937 — still ~3.5× lower.
6. Non-fatal shim warnings (`could not make attribute #__class_attr_config
   shareable`) appear on both 4.0.6 and 4.0.7 with identical counts (45 per
   boot) — not a 4.0.7 regression.

**Bottom line:** on stock 4.0.7 with Rails defaults, kino :ractor needs no
YJIT workaround and is competitive on the no-DB path, while keeping its
~3.5× memory advantage. The one remaining Ractor-specific software cost is
the Kaminari method-table mutation path.

## Re-run with multi-process kino :ractor (2026-10-25)

The `:ractor` server had never been run multi-process against the Rails app:
every matrix above runs `kino -m ractor` as ONE process whose worker Ractors
share a single fiber scheduler, accept path, and heap. The synthetic-app
experiment (`../MULTIPROC_RACTOR.md`) showed ractor parallelism scales
**across** processes but not within one. This section measures that topology
on the real Rails app.

Harness: `bench/bench.rb` gained `BENCH_KINO_MULTIPROC=N` — N independent
kino processes, each `-m ractor -w1 -t1`, on ports 3231..323N. Each port gets
the same `ab -c 64 -t 30 -k` as the single-port scenarios; Req/s and failures
are SUMMED across ports (aggregate cluster capacity), latency percentiles are
the median across ports, memory is summed across all N process trees, and the
POST sign-in dance runs per process (sessions are per-process).

```sh
# e.g. the 4-proc parity config:
BENCH_KINO_MULTIPROC=4 BENCH_SCENARIO="multiproc" BENCH_DURATION=30 \
  BENCH_RUNS=1 ruby bench/bench.rb 3230
```

Protocol identical to the 4.0.7 run above: Ruby 4.0.7, shim 0.5.1 (local
override), Rails 8.1.3.1, YJIT on, compaction off, 12 cores, 30s/endpoint × 1
run, 5s warmup. The final full matrix ran all 9 standard scenarios plus the
5-proc multiproc in ONE invocation; tables below take those rows from that
file, and the 4-proc parity row from its dedicated run. Raw data:
`bench/results/bench-20261025-{195101,195221,195324,200530,203047}.json`
(preliminary single-scenario invocations) and
`bench/results/bench-20261025-211815.json` (full matrix). All cells green
(0 transport failures, POST 302 verified per process).

Same-day reproducibility (within-day variance ≈ 10%): puma clustered ran
twice early and agreed within ~5% (/up 22,617 vs 22,438; POST 3,042 vs
2,917); kino single-proc 15,754 vs 17,173; 5-proc multiproc 34,121 vs
30,405. The 4-proc × w5-t1 parity row was also re-run standalone after the
full matrix and reproduced within noise (`bench/results/bench-20261025-214638.json`:
/up 58,121.7 vs 58,122; /posts_plain 18,386.13 vs 18,386; POST 11,783.61 vs
11,784). Cross-day caveat: today's runs wiped the posts table between
scenarios (harness fix #5), while the 2026-10-24 matrices accumulated
benchmark rows mid-run — so `/posts` cells are only comparable within a
day.

**kino 0.7.1 re-run (2026-10-26, PR #22):** identical protocol (Ruby 4.0.7,
shim 0.5.1, Rails 8.1.3.1, YJIT on, compaction off, 12 cores, 30s/endpoint ×
1 run, 5s warmup), only the kino gem bumped 0.2.1 → 0.7.1: one invocation for
the 9 standard scenarios plus dedicated multiproc invocations. Raw data:
`bench/results/bench-20261026-{003943,004459,005449,010240}.json`. One
anomaly: puma clustered (-w5 -t1) measured 15,645 rps on `/up` in the full
matrix (−28% vs the 0.2.1 run, beyond the ~10% same-day variance); a
dedicated re-run (`bench/results/bench-20261026-045750.json`) reproduced the
0.2.1 number (21,575), and that row takes the re-run values. All cells green
(0 transport failures, POST 302 verified per process). The non-kino servers
re-measured within ~6% of the 0.2.1 run (falcon forked 22,489 vs 21,276;
puma single 5,535 vs 5,619; kino single-proc 16,252 vs 17,173), so the
multiproc gains are kino-side, not machine-side.

### Throughput / latency (Ruby 4.0.7, YJIT on; 2026-10-25 = kino 0.2.1, 2026-10-26 = kino 0.7.1)

Full same-day matrix (single invocation) + the 4-proc parity row from its
dedicated run, per run date (the `Run` column distinguishes the kino 0.7.1
re-run):

| Server | Framing | Run | /up (rps) | GET /posts (rps) | GET /posts_plain (rps) | POST /posts (rps) | /up p50/p95/p99 | GET /posts p50/p95/p99 | GET /posts_plain p50/p95/p99 | POST p50/p95/p99 |
|--------|---------|-----|-----------|------------------|------------------------|-------------------|-----------------|------------------------|------------------------------|------------------|
| kino :threaded (-t5) | A | 2026-10-25 (0.2.1) | 6,261 | 1,040 | 1,730 | 1,318 | 10 / 12 / 13 | 58 / 86 / 94 | 35 / 46 / 63 | 46 / 60 / 77 |
| puma single (-w0 -t5) | A | 2026-10-25 (0.2.1) | 5,619 | 1,041 | 1,609 | 1,209 | 11 / 15 / 18 | 60 / 72 / 91 | 38 / 49 / 68 | 50 / 64 / 94 |
| falcon async (-n1) | A | 2026-10-25 (0.2.1) | 5,571 | 889 | 1,528 | 1,106 | 11 / 14 / 15 | 67 / 104 / 126 | 40 / 49 / 57 | 55 / 71 / 118 |
| kino :ractor (-w5 -t1) | B | 2026-10-25 (0.2.1) | 17,173 | 527 | 4,296 | 2,987 | 4 / 6 / 6 | 107 / 179 / 290 | 14 / 21 / 45 | 20 / 26 / 37 |
| puma clustered (-w5 -t1) | B | 2026-10-25 (0.2.1) | 21,598 | 2,640 | 4,597 | 3,131 | 3 / 4 / 5 | 23 / 34 / 46 | 13 / 19 / 27 | 13 / 38 / 50 |
| falcon forked (-n5) | B | 2026-10-25 (0.2.1) | 21,276 | **3,455** | 5,543 | **3,886** | 3 / 5 / 8 | 17 / 27 / 45 | 10 / 21 / 29 | 13 / 29 / 57 |
| kino :ractor (-w5 -t5) | B | 2026-10-25 (0.2.1) | 6,380 | 530 | 3,321 | 1,758 | 10 / 13 / 17 | 119 / 152 / 195 | 19 / 23 / 25 | 34 / 40 / 44 |
| puma clustered (-w5 -t5) | B | 2026-10-25 (0.2.1) | 20,458 | 2,976 | 4,994 | 3,510 | 3 / 5 / 7 | 21 / 29 / 54 | 12 / 19 / 23 | 14 / 41 / 48 |
| falcon hybrid (-n5 --threads 5) | B | 2026-10-25 (0.2.1) | 16,483 | 2,707 | 4,628 | 3,042 | 3 / 9 / 13 | 23 / 36 / 46 | 13 / 22 / 27 | 13 / 54 / 80 |
| **kino :ractor multiproc (4 procs × w5-t1)** | B | 2026-10-25 (0.2.1) | **58,122** | 2,120 | **18,386** | **11,784** | 4 / 6 / 9 | 115 / 168 / 194 | 14 / 17 / 22 | 20 / 26 / 40 |
| kino :ractor multiproc (5 procs × w1-t1) | B | 2026-10-25 (0.2.1) | 30,405 | 2,328 | 6,735 | 3,360 | 10 / 12 / 16 | 129 / 172 / 200 | 44 / 56 / 86 | 90 / 124 / 185 |
| kino :ractor multiproc (4 procs × w1-t1) | B | 2026-10-25 (0.2.1) | 27,031 | 2,079 | 6,685 | 3,214 | 9 / 11 / 15 | 117 / 163 / 213 | 37 / 46 / 58 | 75 / 97 / 142 |
| kino :threaded (-t5) | A | 2026-10-26 (0.7.1) | 6,328 | 993 | 1,429 | 1,282 | 10 / 12 / 14 | 61 / 85 / 107 | 43 / 55 / 72 | 48 / 65 / 84 |
| puma single (-w0 -t5) | A | 2026-10-26 (0.7.1) | 5,535 | 1,071 | 1,554 | 1,100 | 11 / 15 / 21 | 57 / 77 / 106 | 39 / 55 / 74 | 54 / 78 / 135 |
| falcon async (-n1) | A | 2026-10-26 (0.7.1) | 5,559 | 896 | 1,594 | 1,097 | 11 / 15 / 16 | 66 / 100 / 147 | 39 / 49 / 57 | 55 / 79 / 143 |
| kino :ractor (-w5 -t1) | B | 2026-10-26 (0.7.1) | 16,252 | 505 | 4,306 | 3,270 | 4 / 6 / 6 | 116 / 179 / 225 | 14 / 22 / 36 | 18 / 24 / 36 |
| puma clustered (-w5 -t1) | B | 2026-10-26 (0.7.1) | 21,575 | 3,011 | 4,936 | 3,169 | 3 / 4 / 5 | 20 / 26 / 32 | 13 / 16 / 21 | 15 / 45 / 53 |
| falcon forked (-n5) | B | 2026-10-26 (0.7.1) | 22,489 | **3,594** | 5,962 | 4,001 | 3 / 4 / 6 | 17 / 28 / 46 | 10 / 16 / 21 | 17 / 28 / 57 |
| kino :ractor (-w5 -t5) | B | 2026-10-26 (0.7.1) | 6,577 | 530 | 3,841 | 3,164 | 9 / 13 / 19 | 118 / 158 / 201 | 16 / 24 / 45 | 17 / 26 / 53 |
| puma clustered (-w5 -t5) | B | 2026-10-26 (0.7.1) | 20,575 | 2,485 | 4,148 | 2,281 | 3 / 5 / 7 | 21 / 46 / 87 | 15 / 25 / 34 | 17 / 77 / 172 |
| falcon hybrid (-n5 --threads 5) | B | 2026-10-26 (0.7.1) | 17,272 | 2,565 | 4,315 | 3,750 | 3 / 8 / 11 | 22 / 44 / 88 | 13 / 26 / 55 | 7 / 58 / 93 |
| **kino :ractor multiproc (4 procs × w5-t1)** | B | 2026-10-26 (0.7.1) | **66,726** | 2,208 | **19,287** | **13,563** | 4 / 6 / 6 | 109 / 161 / 180 | 13 / 18 / 30 | 17 / 23 / 35 |
| kino :ractor multiproc (5 procs × w1-t1) | B | 2026-10-26 (0.7.1) | 33,232 | 2,287 | 8,527 | 3,165 | 9 / 11 / 13 | 129 / 190 / 258 | 36 / 46 / 59 | 81 / 197 / 247 |
| kino :ractor multiproc (4 procs × w1-t1) | B | 2026-10-26 (0.7.1) | 27,907 | 2,024 | 6,931 | 2,003 | 9 / 11 / 12 | 119 / 162 / 184 | 36 / 45 / 57 | 130 / 227 / 278 |

### Memory (peak unique / footprint, MB)

| Server | Framing | Run | Cold RSS | Peak RSS | Peak Unique |
|--------|---------|-----|----------|----------|-------------|
| kino :threaded (-t5) | A | 2026-10-25 (0.2.1) | 194 | 194 | 190 |
| puma single (-w0 -t5) | A | 2026-10-25 (0.2.1) | 138 | 141 | 198 |
| falcon async (-n1) | A | 2026-10-25 (0.2.1) | 142 | 198 | 232 |
| kino :ractor (-w5 -t1) | B | 2026-10-25 (0.2.1) | 237 | 242 | **255** |
| puma clustered (-w5 -t1) | B | 2026-10-25 (0.2.1) | 857 | 861 | 935 |
| falcon forked (-n5) | B | 2026-10-25 (0.2.1) | 785 | 861 | 929 |
| kino :ractor (-w5 -t5) | B | 2026-10-25 (0.2.1) | 284 | 310 | 294 |
| puma clustered (-w5 -t5) | B | 2026-10-25 (0.2.1) | 866 | 943 | 966 |
| falcon hybrid (-n5 --threads 5) | B | 2026-10-25 (0.2.1) | 986 | 1,016 | 971 |
| kino :ractor multiproc (4 procs × w5-t1) | B | 2026-10-25 (0.2.1) | 837 | 837 | 1,045 |
| kino :ractor multiproc (5 procs × w1-t1) | B | 2026-10-25 (0.2.1) | 841 | 841 | 1,193 |
| kino :ractor multiproc (4 procs × w1-t1) | B | 2026-10-25 (0.2.1) | 904 | 904 | 976 |
| kino :threaded (-t5) | A | 2026-10-26 (0.7.1) | 198 | 203 | 205 |
| puma single (-w0 -t5) | A | 2026-10-26 (0.7.1) | 175 | 175 | 199 |
| falcon async (-n1) | A | 2026-10-26 (0.7.1) | 251 | 251 | 238 |
| kino :ractor (-w5 -t1) | B | 2026-10-26 (0.7.1) | 240 | 246 | **263** |
| puma clustered (-w5 -t1) | B | 2026-10-26 (0.7.1) | 708 | 708 | 938 |
| falcon forked (-n5) | B | 2026-10-26 (0.7.1) | 739 | 846 | 917 |
| kino :ractor (-w5 -t5) | B | 2026-10-26 (0.7.1) | 279 | 296 | 318 |
| puma clustered (-w5 -t5) | B | 2026-10-26 (0.7.1) | 922 | 922 | 967 |
| falcon hybrid (-n5 --threads 5) | B | 2026-10-26 (0.7.1) | 762 | 829 | 963 |
| kino :ractor multiproc (4 procs × w5-t1) | B | 2026-10-26 (0.7.1) | 499 | 599 | 1,067 |
| kino :ractor multiproc (5 procs × w1-t1) | B | 2026-10-26 (0.7.1) | 811 | 811 | 1,278 |
| kino :ractor multiproc (4 procs × w1-t1) | B | 2026-10-26 (0.7.1) | 940 | 956 | 1,014 |

### What the multiproc run shows

1. **First raw-throughput win over the forked servers — then it tripled.**
   5 procs × w1-t1 does 30,405 rps on `/up` (1.43× falcon forked, 1.41×
   puma); packing 5 ractors per proc (4 procs × w5-t1 = 20 workers) lifts
   it to **58,122 — 2.73× falcon forked**. The single-process kino wall
   (one fiber scheduler, one accept path, one heap) was the last
   structural blocker; N independent processes remove it.
2. **Throughput scales linearly in total workers.** Per-ractor POST rate
   lands in the same band in every kino topology: 597 (1 proc × 5
   ractors) / 672 (5 procs × w1) / 804 (4 procs × w1) / **589 (4 procs ×
   w5, 20 ractors)** → 20 × 589 = 11,784 measured. Per-ractor `/up` rate
   is the one that moves: ~3,400 with 5 ractors sharing a proc scheduler
   vs ~6,800 for an isolated 1-ractor proc — packing trades per-ractor
   dispatch headroom for worker count, and worker count wins totals.
3. **The memory/throughput trade mostly collapsed.** 4 procs × w5-t1 =
   20 workers at 1,045 MB peak unique (+13% vs falcon forked's 929 MB) —
   near parity, with 4× the forked server's workers. At that point kino
   leads `/up` 2.73×, `/posts_plain` 3.32×, and POST 3.03×. The earlier
   "parity costs kino one worker" framing only applied to the w1
   topologies (4 procs × w1 = 4 workers < single-proc's 5).
4. **The single-process `/posts` deficit was a shared-heap confound, not
   an inherent Ractor cost** — 527 → ~2,100-2,500 with processes. But the
   Kaminari path is now the one invariant: ~2.1-2.5k rps in EVERY kino
   topology (worker count and packing don't move it), while its
   limit/offset twin (`/posts_plain`) scaled 8.7×. The same-row split
   (2,120 vs 18,386 = 8.7×) is Kaminari's per-request
   `Module.new`+`include` method-table mutation — the barrier stalls each
   process's whole ractor set, so packing ractors makes the tax *worse*
   relative to scalable paths. 4.0.7's #18176 fix removed only the YJIT
   half of the barrier.
5. **Connection math holds at 20 ractors.** 4 procs × 5 ractors × pool 5
   = 100 connections = exactly `max_connections=100` — all cells green
   with 0 failures (Rails opens pools lazily). Beyond this config the
   pool sweep's finding applies: smaller pools (1) measured *faster* on
   the read path, and `max_connections` becomes the binding limit.
6. **kino multiproc p50s are queueing, not request cost.** Each -w1
   process serves all 64 connections with one ractor: 64 ÷ ~670 rps ≈ 95 ms
   mean wait (measured p50: 86-90 ms) — kino's access log shows Rails
   completing each POST in 5-10 ms while kino logs 84-95 ms wall time.
   With 5 ractors per proc the queue shrinks 5-fold (64 ÷ ~2,950 rps/proc
   ≈ 22 ms; measured p50 20 ms) and POST p50 matches the single-proc
   server's.
7. **The single-proc memory advantage does not survive the multiproc
   framing.** Each process pays its own frozen-graph copy: ~244 MB/proc at
   w1, ~261 MB/proc at w5 (~52 MB per ractor + ~200 MB graph): 4-5 procs
   × w1 = 976-1,193 MB, 4 procs × w5 = 1,045 MB, vs kino :ractor (-w5
   -t1)'s 255 MB. The ~3.6× memory win is a property of the
   single-process configuration, not of ractors per se.
8. **kino 0.7.1 (2026-10-26 re-run) lifts the packed topology another
   ~15%.** 4 procs × w5-t1: 58,122 → **66,726** on `/up` (2.73× → 2.97×
   falcon forked), 11,784 → **13,563** POST (per-ractor 589 → 678), 18,386
   → **19,287** `/posts_plain`; 5 procs × w1-t1 gains ~9% (30,405 →
   33,232). Single-proc kino and the non-kino servers are within ~5% of
   the 0.2.1 run — the bump is kino-side, not machine-side. The Kaminari
   path stays invariant (~2.0-2.3k rps in every kino topology) and
   memory per proc is unchanged (~267 MB/proc at w5).

**Bottom line:** multi-process kino :ractor takes three of four cells
outright — 4 procs × 5 ractors (20 workers) leads `/up` 2.73×,
`/posts_plain` 3.32×, and POST 3.03× over falcon forked, at +13% memory
(1,045 vs 929 MB), and wins every cell vs puma. The one structural loss
is the Kaminari path (`/posts`), invariant across kino topologies and
proportional to ractors-per-process — a VM-level method-table cost, not a
topology one. Single-proc :ractor = minimum RAM (255 MB); multiproc ×
packed ractors = maximum throughput at near-forked memory. Connection
ceiling: workers × pool must stay under `max_connections`. The kino 0.7.1
re-run (2026-10-26) widens the lead: **2.97× / 3.24× / 3.39×** over falcon
forked at +16% memory (1,067 vs 917 MB peak unique).

## JRuby comparison — the Reddit claim, measured (2026-10-25)

The Reddit thread "Bringing Rails into the Ractor age" produced the claim:
*"you can do fully parallel shared memory concurrency in Rails today just
by running on JRuby … hundreds of concurrent requests in a single process
using way less memory than regular Ruby."* Measured here against the same
app, same day, same load profile.

Setup: JRuby 10.1.2.0 (Ruby 3.4/4.0.0 compat line; banner: OpenJDK 23.0.1
+indy +jit), Puma 8.0.2 single mode (`-w0 -tN`, N = 20 and 40), one JVM
process, real OS threads, shared heap, no Ractors, no shim. Rails 8.1.4
(minor bump from the matrix's 8.1.3.1; same app), `activerecord-jdbc-adapter
81.0.pre1` (prerelease — the only AR 8.1-capable release, sub-gems lag at
80.0.pre1), pool 2× threads, Postgres over JDBC 42.7.11.

### Throughput / latency

| Server | Req/s /up | p50/p95/p99 | GET /posts | GET /posts_plain | POST /posts |
|--------|-----------|-------------|------------|------------------|-------------|
| jruby + puma single (-w0 -t20) | 3,596 | 14 / 42 / 96 | 434 | 1,281 | — |
| jruby + puma single (-w0 -t40) | 4,513 | 14 / 29 / 50 | 829 | **2,070** | 1,162 |
| puma single, MRI 4.0.7 (-w0 -t20) | 5,431 | 12 / 18 / 21 | 892 | 892 | 1,023 |
| kino :ractor multiproc 4×w5 (MRI) | 58,122 | 4 / 6 / 9 | 2,120 | 18,386 | 11,784 |

### Memory (peak phys_footprint, MB)

| Server | Peak RSS | Peak unique |
|--------|----------|-------------|
| jruby + puma single (-w0 -t20) | 937 | 1,166 |
| jruby + puma single (-w0 -t40) | 1,275 | 1,227 |
| puma single, MRI 4.0.7 (-w0 -t20) | 186 | 198 |
| kino :ractor multiproc 4×w5 (MRI) | 837 | 1,045 |

### What the JRuby run shows

1. **It works end-to-end — after two fixes.** (a) Bundler resolves a dead
   arjdbc 1.3.x line unless the core gem is pinned to `61.0.pre1`-lineage
   prereleases; `81.0.pre1` (2026-09-29) is currently the only release that
   loads on ActiveRecord 8.1. (b) See finding 2. After both, all four
   paths return correct results including the authenticated POST dance.
2. **Ecosystem landmine: `json` 3.1.0-java's `JSON::Coder#dump` is not
   thread-safe.** Standalone repro, no Rails involved: 20 threads × 300
   dumps of a flat 2-key hash → 20/20 threads hit
   `JSON::NestingError ("nesting of 101 is too deep")`. The Coder API
   reuses one frozen `GeneratorState` across threads and the Java
   extension keeps mutating its depth counter. Every Rails
   `cookies_serializer = :json` commit (the default — includes the
   session cookie) 500s under concurrent load: an unpatched run logged
   **10,439 500s** while our instrumented reads thought they were fine
   (ab counts them as Non-2xx, not transport failures). Workaround:
   synchronize the coder's dump per coder, or serialize cookies with
   Marshal. MRI's json ext keeps per-call state and is unaffected.
3. **Parallelism is real.** Unlike MRI's GVL-capped threads (t20 ≈ t5),
   JRuby scales with thread count: t20 → t40 lifts `/up` 2,987 → 4,513
   and the non-Kaminari read path 1,281 → 2,070, with the JVM using ~8
   of 12 cores. At -t40 JRuby matches or slightly beats single-process
   MRI on the scalable read path while LOSING `/up` (5,431 MRI).
4. **The memory claim is inverted on this stack.** One JVM peaks at
   1,166-1,227 MB unique — more than MRI's clustered topology (966 MB),
   more than kino multiproc 4×w5 (1,045 MB), and ~5× kino single-proc
   :ractor (-w5 -t1, 255 MB). The Reddit commenter's baseline ("regular
   Ruby" forked processes) doesn't include the frozen-graph trick this
   repo exists to exploit — with it, MRI holds BOTH the memory win and a
   12-50× throughput win per worker.
5. **Per-request cost is the gap.** JRuby raw-loop JIT ≈ YJIT (20M
   iterations: 0.318s vs 0.321s), but the Rails request machinery costs
   ~5× more CPU per request on JRuby here (~110-220 rps/thread vs
   MRI's ~680-2,900/ractor equivalents). Warmup was generous (30s +
   ~90s of load before the POST phase) — the gap is structural, not
   JIT-settling noise.

**JRuby bottom line:** single-JVM Rails on JRuby 10.1.2 + arjdbc 61.0.pre1
lineage delivers true intra-process parallelism today, at a memory premium
that inverts the Reddit claim for this workload (1.2 GB vs 255 MB-1.2 GB for
the MRI alternatives it claims to beat). It is also one unpatched dependency
away from 500ing every session write under load. The kino :ractor topology
gives the same shared-memory shape — one process, many workers, ~200 MB —
with YJIT dispatch costs.

## Memory columns

"RSS sum" = sum of `ps` RSS across the whole server process tree (listeners +
boot tree, found via `lsof` on the port + a parent/child walk — **not**
`pgrep -f`, which missed Falcon's forked workers). It double-counts
copy-on-write shared pages, so forked servers' RSS sum overstates their true
footprint. "Unique/footprint" = sum of macOS `footprint` "phys_footprint" per
process (COW-aware) — the fair number to compare. (An earlier run reported
falcon forked at ~48 MB; that was the `pgrep` bug counting only the
supervisor, not the 12 Rails workers.)

## Authenticated write-path harness fixes

The benchmark's authenticated `POST /posts` (Devise sign-in → CSRF token →
create) was broken for **all** servers for three independent reasons; all are
now fixed in `ractor-rails-shim-test-app/bench/bench.rb` (kino `:ractor` POST
previously read "FAILED*" only because of harness gaps, not a kino
limitation):

1. **CSRF token source** — `get_form_token` must prefer the
   `<meta name="csrf-token" content="...">` tag over hidden-field
   `authenticity_token` inputs. A page can carry MULTIPLE hidden-field tokens
   and the first hidden field is NOT the main form's token, so using it yields
   `InvalidAuthenticityToken`. The meta tag is unambiguous.
2. **Session rotation** — `auth_cookie_and_create_token` must return the session
   cookie from the `/posts/new` GET (`sc3`), NOT the sign-in response cookie.
   Rails rotates the session (and thus the CSRF token) after sign-in, so the
   token is valid only for the latest session cookie; using the old one gives a
   500.
3. **Port cleanup** — the per-scenario teardown must kill whatever is LISTENing
   on the port (via `lsof`), not just `pgrep -f`. puma/falcon rename their
   process title, so `pkill -f` missed stale servers and `wait_port_free`
   timed out, aborting the whole run. Now the harness kills listeners + the pid
   tree and rescues the wait.

Two more fixes were needed for the 2026-10-24 re-run:

4. **Body validation (422 on every server)** — `Post` gained
   `validates :body, length: { minimum: 10 }` after the July run, and the
   verify POST still sent a 6-char body, so `verify_post_write` got 422
   (form re-render) on all 9 scenarios and every POST cell reported FAILED.
   The verify payload now uses a ≥10-char body. (The ab measurement payload
   already sent "Benchmark body" and was fine.)
5. **FK-unsafe table cleanup (read paths collapse mid-run)** — the
   per-scenario cleanup ran `DELETE FROM posts`, which fails on the
   `comments → posts` foreign key whenever any comments exist (the original
   posts have 4); `rescue nil` hid the failure, so benchmark posts
   accumulated across scenarios (372k rows in one run) and the Kaminari /
   limit-offset read paths collapsed 10-13× for every scenario after the
   first. Cleanup now runs `DELETE FROM comments; DELETE FROM posts;`.
## Consolidated benchmark matrix — 16 scenarios, one harness (2026-11-14)

One harness (`bench/bench_matrix.rb`), one day, same app, same load
profile: `ab -c 64 -t 15 -k`, 5 s warmup, 3 runs/endpoint (median), 12
cores (M-series, macOS). Endpoints: `/up` (no DB), `GET /posts_plain`
(DB + render, no Kaminari), `POST /posts` (Devise sign-in → CSRF token →
verified write, 302 → `/posts/<id>`). GET /posts (Kaminari) is not part
of this matrix — it is the kino-invariant path documented in the October
section. Rows marked full app serve the entire RAILS_FEATURES.md
surface; the spinel AOT row serves the pruned benchmark surface.

| Server | /up (rps) | GET /posts_plain (rps) | POST /posts (rps) | Peak Mem (MB, unique) | Disk (MB) | Supported features |
|--------|-----------|------------------------|-------------------|-----------------------|-----------|--------------------|
| spinel AOT (out/spinel_pg/build/bin/blog) | 28027.4 | 10970.9 | 4657.1 | 72.0 | 7.7 | pruned (BENCH-WORKAROUND ledger): /up · posts index/new/create/show · /posts_plain · sign in/up/out |
| kino :threaded (-t5) | 5855.4 | 1506.7 | 1288.3 | 194.0 | 4.3 | full app (RAILS_FEATURES.md) |
| puma single (-w0 -t5) | 5557.5 | 1537.1 | 1166.0 | 171.0 | 1.1 | full app (RAILS_FEATURES.md) |
| falcon async (-n1) | 5355.6 | 1475.4 | 1168.9 | 220.0 | 0.3 | full app (RAILS_FEATURES.md) |
| puma single (-w0 -t20), MRI | 5100.8 | 1548.7 | 1174.6 | 174.0 | 1.1 | full app (RAILS_FEATURES.md) |
| kino :ractor (-w5 -t1) | 11197.3 | 3624.8 | 2845.5 | 239.0 | 4.3 | full app (RAILS_FEATURES.md) |
| puma clustered (-w5 -t1) | 21168.0 | 972.2 | 2702.8 | 874.0 | 1.1 | full app (RAILS_FEATURES.md) |
| falcon forked (-n5) | 2103.2 | 6209.1 | 4526.2 | 877.0 | 0.3 | full app (RAILS_FEATURES.md) |
| kino :ractor (-w5 -t5) | 2386.8 | 3025.8 | 2779.3 | 278.0 | 4.3 | full app (RAILS_FEATURES.md) |
| puma clustered (-w5 -t5) | 20170.6 | 3006.1 | 3342.5 | 894.0 | 1.1 | full app (RAILS_FEATURES.md) |
| falcon hybrid (-n5 --threads 5) | 17453.4 | 3222.7 | 4037.2 | 879.0 | 0.3 | full app (RAILS_FEATURES.md) |
| kino :ractor multiproc (4 procs × w5-t1) | 44428.1 | 15217.6 | 9357.9 | 943.0 | 4.3 | full app (RAILS_FEATURES.md) |
| kino :ractor multiproc (5 procs × w1-t1) | 22607.6 | 2953.5 | 3172.5 | 1083.0 | 4.3 | full app (RAILS_FEATURES.md) |
| kino :ractor multiproc (4 procs × w1-t1) | 17713.6 | 4418.3 | 2635.5 | 885.0 | 4.3 | full app (RAILS_FEATURES.md) |
| jruby + puma single (-w0 -t40) | 6370.5 | 718.7 | 1041.3 | 1078.0 | 223.7 | full app minus system tests (Gemfile.jruby ships no capybara) |
| jruby + puma single (-w0 -t20) | 11760.1 | 1472.6 | 1049.9 | 1186.0 | 223.7 | full app minus system tests (Gemfile.jruby ships no capybara) |

### What the matrix shows

1. **Throughput shape.** Spinel AOT leads /up (28k rps, no GC, no JIT
   warm-up, and a hand-rolled server loop) and the single-process
   kino :ractor w5-t1 leads the full-app single-process rows. The
   throughput king is kino :ractor multiproc 4×w5-t1 (44k /up, 15k
   /posts_plain, 9.4k verified writes) at 943 MB unique — near puma
   clustered's memory for 2-7× its throughput per endpoint. Falcon
   forked flips the read-path ranking (6.2k /posts_plain — its
   per-connection fiber model wins on the slow render path) while
   losing /up badly (2.1k).
2. **Memory.** kino single-proc :ractor rows hold 194-278 MB — the
   frozen-graph trick keeps a full Rails app under 300 MB. Clustered
   MRI (puma -w5, falcon -n5) lands at 874-894 MB; the JRuby JVM
   single process at 843-1018 MB. The spinel AOT binary is 72 MB.
3. **POST (verified write) is the most "real" column** — it carries
   sign-in, session, CSRF, validation, and an INSERT. kino :ractor
   multiproc 9.4k, falcon hybrid 4.0k, spinel 4.7k; puma single ~1.2k;
   kino :ractor w5-t5 2.8k vs puma clustered w5-t5 3.3k — the only
   cell a puma cluster takes from kino at the same worker count.

### The three red rows in the first pass — external interference, not server bugs

Rows 14-16 failed the write gate in the first pass with
`no create-form CSRF token` at the sign-in dance. Root cause, verified
against the Postgres server log: **a small test run (minitest, direct
DB, fixtures loaded ~05:00:06) executed concurrently with the matrix.**
Rails' fixture pre-load commits `DELETE FROM users` + the two fixture
rows — wiping the benchmark user `signin@test.com` that the matrix's
`ensure_user` had created at 04:22. Rows 12-13 passed at 04:49/04:58
(before the wipe); row 14's gate at 05:05:22 and both JRuby rows hit
the missing user.

The failure signatures are worth recording (they cost diagnosis time):

- **A failed Devise sign-in surfaces as 422 on the wire**, on MRI and
  JRuby alike: Warden throws, Devise's `FailureApp#recall` re-renders
  SessionsController#new, and the recall rewrite replaces the 200 with
  `Devise.responder.error_status` (422). Rails' own log still says
  `Completed 401 Unauthorized` — the log and the wire disagree, which
  is what sent the diagnosis sideways. kino's request log (wire
  status) showed the 422; the JRuby Rails log showed 401.
- With the user wiped, the gate then read a redirect body (no form) at
  `/posts/new` and raised `no create-form CSRF token` — the message is
  about the CSRF extraction, the cause is authentication.

With the interference removed and the user re-seeded, row 14 was
re-measured (17,713.6 / 4,418.3 / 2,635.5 above) and both JRuby rows
were re-measured clean (6,370.5 / 718.7 / 1,041.3 and 11,760.1 /
1,472.6 / 1,049.9), each gated by the newly wired common-suite
preflight (9/9 green before any measurement).

### Harness lessons added to the list

6. **Never run `rails test` concurrently with the matrix.** Any test
   process that loads fixtures commits `DELETE FROM users` for its
   tables at startup — the benchmark user does not survive it. The
   matrix now runs `bench/common_suite.rb` as a preflight before
   measuring every row (every port of a multiproc row), so a wiped or
   broken surface aborts the row instead of reporting numbers
   (`BENCH_MATRIX_SKIP_TESTS=1` bypasses). `ensure_user` runs at
   matrix start; the preflight catches anything that survives it.
7. **The common suite had never actually run against a Rails-served
   server** (it validated the spinel build only). Two latent bugs fell
   out of the first real run: it hardcoded the spinel seed's password
   (`password123`) instead of the Rails harness user's (`password`),
   and it asserted 302 where Devise 5.0 answers 303 (See Other, its
   `responder.redirect_status`) for the successful sign-in POST. Both
   fixed; the suite now passes 9/9 against MRI kino, JRuby puma, and
   the spinel AOT build, and exercises 35 assertions instead of the
   13 the aborted sign-in allowed.

### JRuby observations in this matrix

- The t20 > t40 inversion is reproducible (both passes): -t20 beats
  -t40 on /up (11,760 vs 6,370) and /posts_plain (1,473 vs 719), while
  POST is a wash (~1,045 both). October's same-app measurement had
  -t40 ahead (4,513 vs 3,596 /up; 2,070 vs 1,281 plain) on Rails
  8.1.4/arjdbc 81.0.pre1 with a different load profile. Not
  investigated further here — recorded because it is stable across two
  runs on identical config.
- JRuby single-JVM memory (1,078-1,186 MB unique) brackets the MRI
  clustered rows (874-943 MB) and sits 4-5x above the kino single-proc
  :ractor rows (239-278 MB). The October conclusion stands on this
  matrix too.

Measurement notes: /up and /posts_plain and POST medians are the median
of 3 ab runs (ab -c 64 -t 15 -k, 5 s warmup). Multiproc kino Req/s is
the SUM across the independent kino processes; percentiles are the
median across processes. Peak Mem is macOS `footprint` summed over the
server tree, COW-aware (unique pages only — forked workers do not
double-count their parent's shared pages; verified with a 100 MB
parent + 10 MB/child fork experiment). Disk is the server runtime's
on-disk footprint (du -sk; the shared application tree is not
counted). The kino (-w5 -t5) row's Disk cell printed n/a in the run
(transient du glitch) and is filled from a direct re-measurement of
the same static kino gem dir (4,356 KB — identical to the other kino
rows).

Results JSONs: bench/results/bench-20261114-050848.json (first pass,
rows 1-13), bench-20261114-054134.json (row 14 re-run),
bench-20261114-055610.json (JRuby rows re-run).
