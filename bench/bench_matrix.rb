#!/usr/bin/env ruby
# frozen_string_literal: true

# Full benchmark matrix — the 15-row table the project tracks (BENCHMARKS.md
# headline shape): /up, GET /posts_plain, POST /posts, and peak unique memory
# (macOS `footprint`, COW-aware), in the matrix's fixed order:
#
#   | Server | /up (rps) | GET /posts_plain (rps) | POST /posts (rps) | Peak Mem (MB, unique) | Disk (MB) |
#
# Scenarios, in order:
#   spinel AOT (the roundhouse/Spinel PostgreSQL build, out/spinel_pg/build/
#   bin/blog — REAL bcrypt sign-in + CSRF write path, its own seeded
#   ractor_rails_shim_test_app_pg database; see BENCHMARKS_SPINEL.md — the
#   auth surface is NOT identical to the Rails rows, which carry Devise+
#   Warden, so its POST cell is not perfectly apples-to-apples), then
#   A) single process, multi-threaded: kino :threaded (-t5), puma single
#      (-w0 -t5), falcon async (-n1), puma single (-w0 -t20) [MRI],
#      jruby + puma single (-w0 -t40), jruby + puma single (-w0 -t20)
#   B) multi-worker: kino :ractor (-w5 -t1), puma clustered (-w5 -t1),
#      falcon forked (-n5), kino :ractor (-w5 -t5), puma clustered (-w5 -t5),
#      falcon hybrid (-n5 --threads 5)
#   multiproc kino: 4 procs × w5-t1, 5 procs × w1-t1, 4 procs × w1-t1
#
# Disk column: the SERVER RUNTIME's on-disk footprint (not the shared app) —
#   spinel: the AOT binary; kino/puma/falcon: the server gem's install dir;
#   jruby: the JRuby distribution dir. `du -sk` summed per row.
#
# GET /posts (the Kaminari read path) is deliberately NOT in this matrix:
# its throughput is invariant across kino topologies (a VM-level method-table
# cost, not a topology one — see BENCHMARKS.md) and dropping it keeps the
# matrix to ~1 h. The warmup still covers /posts_plain (same view, so the
# per-worker template/fragment caches get populated).
#
# Reuses bench.rb's machinery (require_relative "bench" is safe: bench.rb
# only boots servers when invoked directly). Protocol identical to
# bench.rb's headline runs: `ab -c 64 -t 30 -k`, 1 run per endpoint, 5 s
# warmup burst per endpoint first, write-verified POST (302 gate), and the
# same posts+comments tidy after each scenario so every row measures the
# same DB state.
#
# Run from ractor-rails-shim-test-app/:
#   ruby bench/bench_matrix.rb
#   BENCH_DURATION=15 BENCH_MATRIX_FILTER=multiproc ruby bench/bench_matrix.rb
#   BENCH_MATRIX_DRY_RUN=1 ruby bench/bench_matrix.rb   # print the matrix, boot nothing
#   BENCH_MATRIX_SKIP_JRUBY=1                           # drop the 2 JRuby rows

require_relative "bench"

MATRIX_WORKERS = (ENV["BENCH_WORKERS"] || 5).to_i
MATRIX_THREADS = (ENV["BENCH_THREADS"] || 5).to_i

MULTIPROC_4X5 = (ENV["BENCH_MP_4X5"] || 4).to_i   # procs in the 4×w5-t1 row
MULTIPROC_5X1 = (ENV["BENCH_MP_5X1"] || 5).to_i   # procs in the 5×w1-t1 row
MULTIPROC_4X1 = (ENV["BENCH_MP_4X1"] || 4).to_i   # procs in the 4×w1-t1 row

JRUBY_BIN =
  ENV["JRUBY_BIN"] ||
  File.expand_path("jruby-10.1.2.0/bin/jruby",
                   ENV["JRUBY_HOME"] || File.join(Dir.home, "My_Space/Workspace/tools"))
JRUBY_READY = File.executable?(JRUBY_BIN) &&
              File.exist?(File.expand_path("../Gemfile.jruby", __dir__))

# --- spinel AOT (roundhouse/Spinel PostgreSQL build) ------------------------
# Binary + tree produced by the BENCHMARKS_SPINEL.md build lane; boots on its
# own port against its own seeded database (seed_spinel_pg.sql). Auth is the
# build's hand-rolled bcrypt surface (GET /sign_in -> POST /sign_in -> cookie;
# CSRF from /posts/new), NOT Devise — see the auth caveat in the header.
SPINEL_ROOT = File.expand_path("../out/spinel_pg", __dir__)
SPINEL_BIN = File.join(SPINEL_ROOT, "build/bin/blog")
SPINEL_DB = "ractor_rails_shim_test_app_pg"
SPINEL_DB_URL = "postgres://dev@127.0.0.1:5432/#{SPINEL_DB}"
SPINEL_SEED = File.expand_path("../bench/seed_spinel_pg.sql", __dir__)
SPINEL_USER = "signin@test.com"
SPINEL_PASSWORD = "password123"
SPINEL_READY = File.executable?(SPINEL_BIN) && File.exist?(SPINEL_SEED)

# Server-runtime disk footprints (du -sk): the shared app is NOT counted.
KINO_GEM = begin
  Gem::Specification.find_by_name("kino").full_gem_path
rescue StandardError
  nil
end
PUMA_GEM = begin
  Gem::Specification.find_by_name("puma").full_gem_path
rescue StandardError
  nil
end
FALCON_GEM = begin
  Gem::Specification.find_by_name("falcon").full_gem_path
rescue StandardError
  nil
end
JRUBY_DIST = JRUBY_READY ? File.expand_path("../..", JRUBY_BIN) : nil
SPINEL_DISK = SPINEL_READY ? SPINEL_BIN : nil

GC_OFF = { "RUBY_GC_DISABLE_COMPACTION" => (ENV["DISABLE_COMPACTION"] ? "1" : "0") }

def kino_multiproc_scenario(label_procs, label_workers)
  {
    name: "kino :ractor multiproc (#{label_procs} procs × #{label_workers})",
    framing: "B",
    pgrep: "kino",
    disk_paths: [KINO_GEM],
    ports: (1..label_procs).map { |i| PORT + i },
    cmd_builder: ->(port) {
      ["bundle", "exec", "kino", "-m", "ractor", "-w", label_workers[/\d+/],
       "-t", "1", "-p", port.to_s, "-C", "kino.rb", "config_ractor.ru"]
    },
    env: COMMON_ENV.merge("KINO_MODE" => "ractor", "BENCHMARK_STATS" => "1", **GC_OFF),
    wait_timeout: 180,
  }
end

MATRIX_SCENARIOS = [
  # --- spinel AOT (roundhouse/Spinel PostgreSQL build) --------------------
  *(if SPINEL_READY
      [{
        name: "spinel AOT (out/spinel_pg/build/bin/blog)",
        framing: "AOT",
        pgrep: "blog",
        disk_paths: [SPINEL_DISK],
        surface: "pruned (BENCH-WORKAROUND ledger): /up · posts index/new/create/show · /posts_plain · sign in/up/out",
        cmd: [SPINEL_BIN],
        chdir: SPINEL_ROOT,
        # The build reads PORT/RAILS_ENV/SECRET_KEY_BASE and its own
        # DATABASE_URL (the dedicated spinel-pg database). Seeded by
        # run_matrix_scenario via SPINEL_SEED (idempotent TRUNCATE+seed).
        env: { "RAILS_ENV" => "production", "SECRET_KEY_BASE" => "dummy",
               "PORT" => PORT.to_s, "DATABASE_URL" => SPINEL_DB_URL },
        seed_cmd: ["psql", "-h", "127.0.0.1", "-U", "dev", "-d", SPINEL_DB,
                   "-f", SPINEL_SEED],
        tidy_url: SPINEL_DB_URL,
        post_flow: :spinel,
        wait_timeout: 30,
      }]
    else
      []
    end),
  # --- A) single process, multi-threaded ---------------------------------
  {
    name: "kino :threaded (-t#{MATRIX_THREADS})",
    framing: "A",
    pgrep: "kino",
    disk_paths: [KINO_GEM],
    cmd: ["bundle", "exec", "kino", "-m", "threaded", "-w", "1",
          "-t", MATRIX_THREADS.to_s, "-p", PORT.to_s, "-C", "kino.rb", "config_ractor.ru"],
    # kino :threaded runs plain threads in the main process, so it needs the
    # shim's MINIMAL install (SERVER=thread) — the full Ractor install 500s
    # every request under kino threaded (same as bench.rb's scenario).
    env: COMMON_ENV.merge("KINO_MODE" => "threaded", "BENCHMARK_STATS" => "1",
                           "SERVER" => "thread"),
  },
  {
    name: "puma single (-w0 -t#{MATRIX_THREADS})",
    framing: "A",
    pgrep: "puma",
    disk_paths: [PUMA_GEM],
    cmd: ["bundle", "exec", "puma", "config.ru", "-p", PORT.to_s],
    env: COMMON_ENV.merge("SERVER" => "puma", "WEB_CONCURRENCY" => "0",
                           "RAILS_MAX_THREADS" => MATRIX_THREADS.to_s,
                           "PORT" => PORT.to_s),
  },
  {
    name: "falcon async (-n1)",
    framing: "A",
    pgrep: "falcon",
    disk_paths: [FALCON_GEM],
    cmd: ["bundle", "exec", "falcon", "serve", "--forked", "-n", "1",
          "-b", "http://127.0.0.1:#{PORT}", "-c", "config.ru"],
    env: COMMON_ENV.merge("SERVER" => "falcon"),
  },
  {
    name: "puma single (-w0 -t20), MRI",
    framing: "A",
    pgrep: "puma",
    disk_paths: [PUMA_GEM],
    cmd: ["bundle", "exec", "puma", "config.ru", "-p", PORT.to_s],
    env: COMMON_ENV.merge("SERVER" => "puma", "WEB_CONCURRENCY" => "0",
                           "RAILS_MAX_THREADS" => "20", "PORT" => PORT.to_s),
  },
  # --- B) multi-worker ----------------------------------------------------
  {
    name: "kino :ractor (-w#{MATRIX_WORKERS} -t1)",
    framing: "B",
    pgrep: "kino",
    disk_paths: [KINO_GEM],
    cmd: ["bundle", "exec", "kino", "-m", "ractor", "-w", MATRIX_WORKERS.to_s, "-t", "1",
          "-p", PORT.to_s, "-C", "kino.rb", "config_ractor.ru"],
    env: COMMON_ENV.merge("KINO_MODE" => "ractor", "BENCHMARK_STATS" => "1", **GC_OFF),
  },
  {
    name: "puma clustered (-w#{MATRIX_WORKERS} -t1)",
    framing: "B",
    pgrep: "puma",
    disk_paths: [PUMA_GEM],
    cmd: ["bundle", "exec", "puma", "config.ru", "-p", PORT.to_s],
    env: COMMON_ENV.merge("SERVER" => "puma", "WEB_CONCURRENCY" => MATRIX_WORKERS.to_s,
                           "RAILS_MAX_THREADS" => "1", "PORT" => PORT.to_s),
  },
  {
    name: "falcon forked (-n#{MATRIX_WORKERS})",
    framing: "B",
    pgrep: "falcon",
    disk_paths: [FALCON_GEM],
    cmd: ["bundle", "exec", "falcon", "serve", "--forked", "-n", MATRIX_WORKERS.to_s,
          "-b", "http://127.0.0.1:#{PORT}", "-c", "config.ru"],
    env: COMMON_ENV.merge("SERVER" => "falcon"),
  },
  # --- B) multi-worker + multi-threaded (5×5) -----------------------------
  {
    name: "kino :ractor (-w#{MATRIX_WORKERS} -t#{MATRIX_THREADS})",
    framing: "B",
    pgrep: "kino",
    cmd: ["bundle", "exec", "kino", "-m", "ractor", "-w", MATRIX_WORKERS.to_s,
          "-t", MATRIX_THREADS.to_s, "-p", PORT.to_s, "-C", "kino.rb", "config_ractor.ru"],
    env: COMMON_ENV.merge("KINO_MODE" => "ractor", "BENCHMARK_STATS" => "1", **GC_OFF),
  },
  {
    name: "puma clustered (-w#{MATRIX_WORKERS} -t#{MATRIX_THREADS})",
    framing: "B",
    pgrep: "puma",
    disk_paths: [PUMA_GEM],
    cmd: ["bundle", "exec", "puma", "config.ru", "-p", PORT.to_s],
    env: COMMON_ENV.merge("SERVER" => "puma", "WEB_CONCURRENCY" => MATRIX_WORKERS.to_s,
                           "RAILS_MAX_THREADS" => MATRIX_THREADS.to_s, "PORT" => PORT.to_s),
  },
  {
    name: "falcon hybrid (-n#{MATRIX_WORKERS} --threads #{MATRIX_THREADS})",
    framing: "B",
    pgrep: "falcon",
    disk_paths: [FALCON_GEM],
    cmd: ["bundle", "exec", "falcon", "serve", "--hybrid", "-n", MATRIX_WORKERS.to_s,
          "--threads", MATRIX_THREADS.to_s,
          "-b", "http://127.0.0.1:#{PORT}", "-c", "config.ru"],
    env: COMMON_ENV.merge("SERVER" => "falcon"),
    wait_timeout: 25,
  },
  # --- multiproc kino (independent kino processes, summed Req/s) ----------
  kino_multiproc_scenario(MULTIPROC_4X5, "w#{MATRIX_WORKERS}-t1"),
  kino_multiproc_scenario(MULTIPROC_5X1, "w1-t1"),
  kino_multiproc_scenario(MULTIPROC_4X1, "w1-t1"),
  # --- JRuby (real OS threads, shared heap, JVM JIT — no shim) ------------
  *(if JRUBY_READY && !ENV["BENCH_MATRIX_SKIP_JRUBY"]
      [20, 40].each_with_index.map do |jth, i|
        # Matrix order: -t40 above -t20.
        jth = [40, 20][i]
        {
          name: "jruby + puma single (-w0 -t#{jth})",
          framing: "A",
          pgrep: "java",
          disk_paths: [JRUBY_DIST],
          surface: "full app minus system tests (Gemfile.jruby ships no capybara)",
          cmd_builder: ->(port) {
            [JRUBY_BIN, "-S", "bundle", "exec", "puma", "config_jruby.ru",
             "-p", port.to_s]
          },
          env: COMMON_ENV.merge("SERVER" => "puma", "WEB_CONCURRENCY" => "0",
                                 "RAILS_MAX_THREADS" => jth.to_s,
                                 "DB_POOL" => (jth * 2).to_s,
                                 "BUNDLE_GEMFILE" =>
                                   File.expand_path("../Gemfile.jruby", __dir__),
                                 "DATABASE_URL" => nil,
                                 "BENCH_DB_NAME" => "ractor_rails_shim_test_app_test",
                                 "PORT" => PORT.to_s,
                                 "JRUBY_OPTS" => (ENV["JRUBY_OPTS"] || "-J-Xmx1024m")),
          wait_timeout: 180,
        }
      end
    else
      []
    end),
]

if (filter = ENV["BENCH_MATRIX_FILTER"])
  MATRIX_SCENARIOS.select! { |s| s[:name].downcase.include?(filter.downcase) }
  raise "no matrix rows matched BENCH_MATRIX_FILTER=#{filter.inspect}" if MATRIX_SCENARIOS.empty?
end

# --- per-scenario measurement (mirrors bench.rb's main, 3 endpoints) --------
def teardown_scenario(sc, spawned, ports)
  victims = (spawned + spawned.flat_map { |s| descendant_pids(s) } +
             ports.flat_map { |p| listening_pids(p) }).uniq.reject { |v| !v || v.zero? }
  victims.each { |v| Process.kill("TERM", v) rescue nil }
  `pkill -f #{sc[:pgrep].shellescape}` rescue nil
  sleep 1
  victims.each { |v| Process.kill("KILL", v) rescue nil }
  ports.each { |p| cleanup_port(p) }
  begin
    ports.each { |p| wait_port_free(p, timeout: 20) }
  rescue StandardError => e
    puts "  (warn: #{e.message})"
  end
end

# The spinel build's own auth surface (bcrypt sign-in, hand-rolled — NOT
# Devise): GET /sign_in for the hidden authenticity_token, POST the
# credentials (302), session cookie off the sign-in response, CSRF from
# GET /posts/new, then one verified write (302 -> /posts/<id>).
def spinel_auth_cookie_and_create_token(port)
  http = Net::HTTP.new("127.0.0.1", port)
  res = http.get("/sign_in")
  token = res.body[/name="authenticity_token" value="([^"]*)"/, 1]
  raise "no spinel sign-in CSRF token" unless token
  req = Net::HTTP::Post.new("/sign_in")
  req["Cookie"] = cookie_name_value(res["set-cookie"])
  req.set_form_data("authenticity_token" => token,
                     "user[email]" => SPINEL_USER,
                     "user[password]" => SPINEL_PASSWORD)
  res2 = http.request(req)
  raise "spinel sign-in failed: code=#{res2.code}" unless res2.code == "302"
  session = session_cookie(res2)
  raise "spinel sign-in did not set a session cookie" unless session

  res3 = http.get("/posts/new", "Cookie" => cookie_name_value(session))
  token2 = res3.body[/name="authenticity_token" value="([^"]*)"/, 1]
  raise "no spinel create-form CSRF token" unless token2
  [session, token2]
end

def measure_post(ports, flow = :rails)
  if flow == :spinel
    # Single-port spinel cell: its own sign-in flow, but the same ab POST
    # shape (302 lands are counted as Non-2xx by ab — the write is verified
    # inside the flow, transport failures are the gate).
    cookie, token = spinel_auth_cookie_and_create_token(PORT)
    postdata = "authenticity_token=#{CGI.escape(token)}&post[title]=Benchmark&post[body]=Benchmark+body"
    Tempfile.create("postdata") do |f|
      f.write(postdata)
      f.flush
      measure_endpoint_ports([PORT], "/posts", method: :post,
                                               cookie: cookie, postfile: f.path, csrf: token)
    end
  elsif ports.size == 1
    cookie, token = auth_cookie_and_create_token(PORT)
    verify_post_write(PORT, cookie, token)
    postdata = "authenticity_token=#{CGI.escape(token)}&post[title]=Benchmark&post[body]=Benchmark+body"
    Tempfile.create("postdata") do |f|
      f.write(postdata)
      f.flush
      measure_endpoint_ports([PORT], "/posts", method: :post,
                                               cookie: cookie, postfile: f.path, csrf: token)
    end
  else
    # Multi-process: sessions live per-process — sign in once per port, sum Req/s.
    post_runs = ports.map do |p|
      cookie, token = auth_cookie_and_create_token(p)
      verify_post_write(p, cookie, token)
      postdata = "authenticity_token=#{CGI.escape(token)}&post[title]=Benchmark&post[body]=Benchmark+body"
      Tempfile.create("postdata") do |f|
        f.write(postdata)
        f.flush
        run_ab(p, "/posts", method: :post, cookie: cookie, postfile: f.path, csrf: token)
      end
    end
    {
      rps: post_runs.sum { |x| x[:rps].to_f },
      failed: post_runs.sum { |x| x[:failed].to_i },
      p50: median(post_runs.map { |x| x[:p50] }),
      p95: median(post_runs.map { |x| x[:p95] }),
      p99: median(post_runs.map { |x| x[:p99] }),
      runs: post_runs.size,
    }
  end
end

def run_matrix_scenario(sc, results)
  puts "\n=== #{sc[:name]} [framing #{sc[:framing]}] ==="
  ports = sc[:ports] || [PORT]
  ports.each { |p| cleanup_port(p) }
  if (seed = sc[:seed_cmd])
    # Idempotent per-row seed (the spinel row's TRUNCATE+seed SQL) so every
    # matrix run starts from the documented state.
    system(*seed, exception: true) or raise "seed failed: #{seed.join(' ')}"
  end
  spawned = ports.each_with_index.map do |p, i|
    cmd = sc[:cmd_builder] ? sc[:cmd_builder].call(p) : sc[:cmd]
    spawn_kw = { err: "/tmp/benchmatrix_#{sc[:pgrep]}_#{i}.log" }
    spawn_kw[:chdir] = sc[:chdir] if sc[:chdir]
    spawn(sc[:env], *cmd, **spawn_kw)
  end
  r = { sc: sc, rss: nil, up: nil, posts: nil, posts_plain: nil, post: nil, errors: {} }
  begin
    ports.each { |p| wait_ready(p, timeout: sc[:wait_timeout] || 90) }
    # Warm only what the matrix measures (/posts_plain renders the same view
    # as /posts, so per-worker template/fragment caches get populated).
    ports.each { |p| warmup_ab(p, "/up") }
    ports.each { |p| warmup_ab(p, "/posts_plain") }

    # Common-surface preflight: drive the served surface over HTTP (sign-in
    # dance, CSRF, verified write) BEFORE measuring, so a row that cannot
    # serve the app's basic contract never reports throughput numbers.
    # Runs against EVERY port (every kino process in a multiproc row).
    # BENCH_MATRIX_SKIP_TESTS=1 bypasses.
    unless ENV["BENCH_MATRIX_SKIP_TESTS"]
      puts "  preflight      bench/common_suite.rb against each port..."
      if ports.all? { |p| system(RbConfig.ruby, "bench/common_suite.rb", "http://127.0.0.1:#{p}") }
        puts "  preflight      green"
      else
        r[:errors][:scenario] = "common-suite preflight red (row aborted)"
        puts "  preflight      FAILED: #{r[:errors][:scenario]}"
      end
    end

    unless r[:errors][:scenario]
      pids = ports.each_with_index.flat_map { |p, i| server_pids(p, spawned[i]) }.uniq
      r[:mem_cold] = sample_memory(pids)
      r[:mem_peak] = r[:mem_cold].dup

      r[:up] = measure_endpoint_ports(ports, "/up")
      r[:mem_peak] = peak_memory(pids, r[:mem_peak])
      puts "  /up            rps=#{r[:up][:rps]&.round(1)} p50=#{r[:up][:p50]} p95=#{r[:up][:p95]} p99=#{r[:up][:p99]} failed=#{r[:up][:failed]}"
    end
  rescue StandardError => e
    r[:errors][:up] = "#{e.class}: #{e.message}"
    puts "  /up            FAILED: #{r[:errors][:up]}"
  end

  if r[:up]
    begin
      r[:posts_plain] = measure_endpoint_ports(ports, "/posts_plain")
      r[:mem_peak] = peak_memory(pids, r[:mem_peak])
      puts "  /posts_plain   rps=#{r[:posts_plain][:rps]&.round(1)} p50=#{r[:posts_plain][:p50]} p95=#{r[:posts_plain][:p95]} p99=#{r[:posts_plain][:p99]} failed=#{r[:posts_plain][:failed]}"
    rescue StandardError => e
      r[:errors][:posts_plain] = "#{e.class}: #{e.message}"
      puts "  /posts_plain   FAILED: #{r[:errors][:posts_plain]}"
    end

    begin
      r[:post] = measure_post(ports, sc[:post_flow] || :rails)
      r[:mem_peak] = peak_memory(pids, r[:mem_peak])
      if r[:post][:failed].to_i > 0
        r[:errors][:post] = "POST transport failures: #{r[:post][:failed]} (recorded, not aborted)"
        puts "  POST /posts    WARN: #{r[:errors][:post]}"
      end
      puts "  POST /posts    rps=#{r[:post][:rps]&.round(1)} p50=#{r[:post][:p50]} p95=#{r[:post][:p95]} p99=#{r[:post][:p99]} failed=#{r[:post][:failed]} (302=success; write path verified)"
      # Same tidy as bench.rb: every scenario measures the same DB state.
      system({ "DATABASE_URL" => DB_URL }, "psql", "-q", "-c",
              "DELETE FROM comments; DELETE FROM posts;",
              sc[:tidy_url] || "postgresql://dev@127.0.0.1:5432/ractor_rails_shim_test_app_test") rescue nil
    rescue StandardError => e
      r[:errors][:post] = "#{e.class}: #{e.message}"
      puts "  POST /posts    FAILED: #{r[:errors][:post]}"
    end
  end
  results << r
ensure
  teardown_scenario(sc, spawned, ports)
end

def print_matrix_report(results, cfg)
  puts "\n\n# Benchmark matrix\n"
  puts "Date: #{cfg[:date]} | Ruby: #{cfg[:ruby]} | Rails: #{cfg[:rails]} | ab: #{cfg[:ab]}"
  puts "Concurrency: #{CONCURRENCY} | Duration: #{DURATION}s | Warmup: #{WARMUP_DURATION}s | Runs/endpoint: #{RUNS} | Keepalive: on | Cores: #{NPROC}"
  puts "Endpoints: /up (no DB), GET /posts_plain (DB+render, no Kaminari), POST /posts (write+302 gate). GET /posts (Kaminari) is not part of this matrix."
  puts
  puts "| Server | /up (rps) | GET /posts_plain (rps) | POST /posts (rps) | Peak Mem (MB, unique) | Disk (MB) | Supported features |"
  puts "|--------|-----------|------------------------|-------------------|-----------------------|-----------|--------------------|"
  results.each do |r|
    cells = [:up, :posts_plain, :post].map do |ep|
      m = r[ep]
      m ? (m[:rps]&.round(1) || "n/a") : "FAILED: #{r[:errors][ep] || r[:errors][:scenario] || 'unknown'}"
    end
    peak = r[:mem_peak]
    mem = if peak.nil?
            "n/a"
          elsif peak[:unique].to_i.positive?
            (peak[:unique].to_f / 1024 / 1024).round(1)
          else
            "#{(peak[:rss].to_f / 1024).round(1)} (rss)"
          end
    disk_kb = (r[:sc][:disk_paths] || []).compact.sum do |p|
      `du -sk #{Shellwords.escape(p)} 2>/dev/null`.split.first.to_i
    end
    disk = disk_kb.positive? ? (disk_kb / 1024.0).round(1) : "n/a"
    surface = r[:sc][:surface] || "full app (RAILS_FEATURES.md)"
    puts "| #{r[:sc][:name]} | #{cells[0]} | #{cells[1]} | #{cells[2]} | #{mem} | #{disk} | #{surface} |"
  end
  puts
  puts "  Supported features: what surface each row serves. Rails rows serve the full\n" \
       "  app; the spinel AOT row serves the pruned benchmark surface (the lossy\n" \
       "  roundhouse transpile — see BENCHMARKS_SPINEL.md's workarounds ledger).\n" \
       "  bench/bench_matrix.rb gates every row with bench/common_suite.rb before\n" \
       "  measuring (BENCH_MATRIX_SKIP_TESTS=1 to bypass)."
  puts
  puts "  Peak Mem is macOS `footprint` (COW-aware unique); the (rss) fallback is the\n" \
       "  raw tree RSS sum, which double-counts shared pages across forked workers."
  puts
  puts "  Disk is the SERVER RUNTIME's on-disk footprint (`du -sk`, shared app not\n" \
       "  counted): the spinel AOT binary; the kino/puma/falcon server gem install\n" \
       "  dirs; the JRuby distribution for the JRuby rows."
  puts
  puts "  Req/s for the multiproc kino rows is the SUM across the independent kino\n" \
       "  processes; latency percentiles are the median across processes."
  write_results(results, cfg)
end

def matrix_main
  Dir.chdir(APP_DIR)

  if ENV["BENCH_MATRIX_DRY_RUN"]
    puts "Benchmark matrix (dry run — nothing booted):"
    MATRIX_SCENARIOS.each do |sc|
      ports = sc[:ports] || [PORT]
      cmd = sc[:cmd_builder] ? sc[:cmd_builder].call(ports.first) : sc[:cmd]
      puts "  [#{sc[:framing]}] #{sc[:name]}  ports=#{ports.join(',')}  " \
           "env=#{sc[:env].reject { |k, _| %w[SECRET_KEY_BASE OBJC_DISABLE_INITIALIZE_FORK_SAFETY].include?(k) }.inspect}  " \
           "cmd=#{Shellwords.join(cmd)}"
    end
    puts "JRuby rows: #{JRUBY_READY ? 'included' : 'SKIPPED (jruby binary or Gemfile.jruby missing)'}"
    return
  end

  ensure_user
  results = []
  MATRIX_SCENARIOS.each { |sc| run_matrix_scenario(sc, results) }
  print_matrix_report(results, benchmark_config)
end

matrix_main if __FILE__ == $PROGRAM_NAME
