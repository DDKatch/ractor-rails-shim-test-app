#!/usr/bin/env ruby
# Spinel (roundhouse AOT) benchmark for ractor-rails-shim-test-app.
# Boots the compiled binary from out/spinel/build/bin/blog on PORT (default 3030),
# then runs the same 4-endpoint protocol as bench/bench.rb:
#   /up          GET  no-DB health/dispatch path
#   /posts       GET  DB + render (Kaminari pagination)
#   /posts_plain GET  same page via limit/offset (no Kaminari)
#   POST /posts  write path (302 redirect; CSRF token + session cookie dance)
# Usage:
#   ruby bench/bench_spinel.rb [PORT]
#   BENCH_SKIP_BOOT=1 to benchmark an already-running server.

require "net/http"
require "json"
require "shellwords"
require "fileutils"

ROOT = File.expand_path("..", __dir__)
OUT_DIR = File.join(ROOT, "out/spinel")
PORT = Integer(ARGV[0] || 3030)
DURATION = ENV.fetch("BENCH_DURATION", "20").to_i
RUNS = ENV.fetch("BENCH_RUNS", "3").to_i
CONCURRENCY = ENV.fetch("BENCH_CONCURRENCY", "64").to_i
WARMUP = ENV.fetch("BENCH_WARMUP", "5").to_i
URL = "http://127.0.0.1:#{PORT}"
PID_FILE = "/tmp/spinel_bench_pid"

def wait_ready(deadline = 60)
  deadline.times do
    begin
      Net::HTTP.get_response(URI("#{URL}/up"))
      return true
    rescue StandardError
      sleep 1
    end
  end
  raise "server on :#{PORT} never became ready"
end

def ab(path, method, cookie, token, postfile)
  cmd = ["ab", "-c", CONCURRENCY.to_s, "-t", DURATION.to_s, "-k"]
  if cookie && !cookie.empty? then cmd += ["-H", "Cookie: #{cookie}"] end
  if token && !token.empty? then cmd += ["-H", "X-CSRF-Token: #{token}"] end
  if method == :post
    cmd += ["-T", "application/x-www-form-urlencoded", "-p", postfile]
  end
  cmd << URL + path
  full = cmd.map { |c| Shellwords.escape(c) }.join(" ")
  STDERR.puts "AB-CMD: " + full
  out = `#{full} 2>&1`
  if ENV["BENCH_RESTART_EACH"]
    # macOS quirk: the server holds the previous ab run's 64 keep-alive
    # connections open forever, and the next run's -c 64 connect storm
    # collides on reused 4-tuples ("Can't assign requested address").
    # Restarting the process between ab runs clears the socket table.
    pid = Integer(File.read(PID_FILE).chomp)
    begin Process.kill("TERM", pid); rescue StandardError; end
    sleep 1
    bin = File.join(OUT_DIR, "build/bin/blog")
    log = File.open("log/spinel_bench.log", "a")
    newpid = spawn({ "PORT" => PORT.to_s, "RAILS_ENV" => "production",
                     "SECRET_KEY_BASE" => "dummy" }, bin, out: log, err: log)
    File.write(PID_FILE, newpid.to_s)
    wait_ready
  end
  rps = out[/Requests per second:\s+([\d.]+)/, 1].to_f
  # ab counts 302 redirects as "Non-2xx responses" — on the POST write
  # path that is the SUCCESS shape, so only transport-level failures
  # count here (mirrors bench.rb, which gates on 302 correctness once
  # separately via verify_post_write).
  failures = (out[/Failed requests:\s+(\d+)/, 1] || 0).to_i
  p50 = (out[/\s50%\s+(\d+)/, 1] || 0).to_i
  p95 = (out[/\s95%\s+(\d+)/, 1] || 0).to_i
  p99 = (out[/\s99%\s+(\d+)/, 1] || 0).to_i
  raise "ab gave no throughput for #{path} #{method}\n#{out}" if rps <= 0
  { rps: rps, fail: failures, p50: p50, p95: p95, p99: p99 }
end

def cookie_name_value(header)
  header&.split(";")&.first&.strip
end

def get_form_token(path, cookie = nil)
  uri = URI("#{URL}#{path}")
  req = Net::HTTP::Get.new(uri)
  req["Cookie"] = cookie if cookie
  res = Net::HTTP.start(uri.host, uri.port) { |h| h.request(req) }
  body = res.body.to_s
  token = body[/<meta name="csrf-token" content="([^"]*)"/i, 1] ||
          body[/name="authenticity_token"[^>]*value="([^"]*)"/, 1] ||
          body[/value="([^"]*)"[^>]*name="authenticity_token"/, 1]
  [token, cookie_name_value(res["set-cookie"])]
end

def verify_post_write(cookie, token)
  uri = URI("#{URL}/posts")
  req = Net::HTTP::Post.new(uri)
  req["Cookie"] = cookie_name_value(cookie) if cookie
  req["X-CSRF-Token"] = token if token
  req.set_form_data(
    "post[title]" => "Verify spinel #{Time.now.to_i}",
    "post[body]" => "Verify write path body texte",
    "authenticity_token" => token
  )
  res = Net::HTTP.start(uri.host, uri.port) { |h| h.request(req) }
  { code: res.code, location: res["location"].to_s }
end

def warmup(path, cookie = nil)
  t = Time.now
  n = 0
  begin
    while Time.now - t < WARMUP
      uri = URI("#{URL}#{path}")
      req = Net::HTTP::Get.new(uri)
      req["Cookie"] = cookie if cookie
      Net::HTTP.start(uri.host, uri.port) { |h| h.request(req) }
      n += 1
    end
  rescue StandardError
    return n
  end
  n
end

def footprint_of(pid)
  out = `footprint #{pid} -p 2>/dev/null`
  out[/phys_footprint[^:]*:\s*([\d.]+)/, 1]&.to_f
end

def server_pid
  `/usr/sbin/lsof -ti tcp:#{PORT}`.to_s.lines.first.to_s.strip.to_i
end

unless ENV["BENCH_SKIP_BOOT"]
  bin = File.join(OUT_DIR, "build/bin/blog")
  raise "binary missing (spin build first)" unless File.executable?(bin)
  2.times { begin Process.kill("KILL", Integer(File.read(PID_FILE).chomp)) rescue StandardError; end }
  db = File.join(OUT_DIR, "storage/development.sqlite3")
  raise "seed the SQLite DB first (out/spinel/storage/development.sqlite3)" unless File.exist?(db)
  log = File.open("log/spinel_bench.log", "a")
  pid = spawn({ "PORT" => PORT.to_s, "RAILS_ENV" => "production",
                "SECRET_KEY_BASE" => "dummy" }, bin, out: log, err: log)
  File.write(PID_FILE, pid.to_s)
end

wait_ready
puts "server ready on :#{PORT}"

results = { endpoints: {}, env: { ruby: "spinel-aot", port: PORT, duration: DURATION,
                                 runs: RUNS, concurrency: CONCURRENCY, warmup: WARMUP } }

token, cookie = get_form_token("/posts/new")
puts "form token obtained: #{token ? 'yes' : 'NO'}"

runs_count = 0
["/up", "/posts", "/posts_plain"].each do |path|
  warmup(path, cookie)
  runs = []
  runs_run = 0
  while runs_run < RUNS
    runs << ab(path, :get, cookie, token, nil)
    runs_run += 1
  end
  med = runs.sort_by { |r| r[:rps] }[runs.length / 2]
  results[:endpoints][path] = { median: med, runs: runs }
  puts format("  %-14s median %8.0f rps  p50/p95/p99=%d/%d/%d ms  fails=%d",
              path, med[:rps], med[:p50], med[:p95], med[:p99],
              runs.sum { |r| r[:fail] })
end

verification = verify_post_write(cookie, token)
ok = verification[:code] == "302" && verification[:location] =~ %r{/posts/\d+\z}
puts "POST verify: #{verification.inspect} -> #{ok ? 'OK' : 'FAIL'}"
unless ok
  File.write("bench/results/spinel-bench-WIP.json", JSON.pretty_generate(results))
  raise "POST write path does not persist (#{verification.inspect})"
end

postfile = File.join(OUT_DIR, "..", "..", "bench", "results", "spinel_post_payload.txt")
File.write(postfile,
           "authenticity_token=#{token}&post%5Btitle%5D=Spinel+Bench&post%5Bbody%5D=Benchmark+write+path+body")
warmup("/posts", cookie)
runs_count = 0
runs = []
while runs_count < RUNS
  runs << ab("/posts", :post, cookie, token, postfile)
  runs_count += 1
end
med = runs.sort_by { |r| r[:rps] }[runs.length / 2]
results[:endpoints]["POST /posts"] = { median: med, runs: runs }
puts format("  %-14s median %8.0f rps  p50/p95/p99=%d/%d/%d ms  fails=%d",
            "POST /posts", med[:rps], med[:p50], med[:p95], med[:p99],
            runs.sum { |r| r[:fail] })

if ENV["BENCH_SKIP_BOOT"].nil?
  peak = 0.0
  got = 0
  while got < 8
    f = footprint_of(File.read(PID_FILE).chomp)
    if f && f > 0
      peak = [peak, f].max
      got += 1
    end
    sleep 0.25
  end
  results[:memory_mb] = peak / (1024.0 * 1024.0)
  puts format("phys_footprint: %.0f MB", peak / (1024.0 * 1024.0))
end

stamp = Time.now.strftime("%Y%m%d-%H%M%S")
File.write("bench/results/spinel-bench-#{stamp}.json", JSON.pretty_generate(results))
puts "wrote bench/results/spinel-bench-#{stamp}.json"
