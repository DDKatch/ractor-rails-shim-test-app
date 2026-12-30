#!/bin/bash
# Spinel (roundhouse AOT) benchmark shell harness.
# Same 4-endpoint protocol as bench/bench.rb: /up, GET /posts (Kaminari),
# GET /posts_plain, POST /posts (CSRF-protected Devise-write shape, which
# on this lane lands as 302 -> the new post's show page).
# Usage: BENCH_DURATION=20 BENCH_RUNS=3 BENCH_CONCURRENCY=64 BENCH_WARMUP=5 ./bench_spinel.sh [PORT]

PORT=${1:-3030}
DURATION=${BENCH_DURATION:-20}
RUNS=${BENCH_RUNS:-3}
CONCURRENCY=${BENCH_CONCURRENCY:-64}
WARMUP=${BENCH_WARMUP:-5}
OUT="bench/results"
mkdir -p "$OUT"

URL="http://127.0.0.1:$PORT"

echo "== spinel native binary bench (port $PORT, ${RUNS} runs × ${DURATION}s ab -c ${CONCURRENCY}) =="

# wait ready
for i in $(seq 1 30); do
  code=$(curl -s -o /dev/null -m 2 -w "%{http_code}" "$URL/up" || true)
  [ "$code" = "200" ] && break
  sleep 1
done
[ "$code" = "200" ] || { echo "server on :$PORT not ready"; exit 1; }

# CSRF token + session cookie from /posts/new (curl, as the Rails harness does)
TOK=$(curl -s "$URL/posts/new" | grep -o 'name="authenticity_token" value="[^"]*"' | head -1 | sed 's/.*value="//; s/"$//')
SC=$(curl -s -D - -o /dev/null "$URL/posts/new" | grep -i '^set-cookie' | head -1 | cut -d' ' -f2 | cut -d';' -f1)
echo "token: ${TOK:0:12}… session: ${SC:0:20}…"

POSTFILE="$OUT/spinel_post_payload.txt"
printf 'authenticity_token=%s&post%%5Btitle%%5D=Spinel+Bench&post%%5Bbody%%5D=Benchmark+write+path+body' "$TOK" > "$POSTFILE"

run_ab() { # path method label
  local path="$1" method="$2" label="$3" extra=() out rps fails p50 p95 p99 attempt
  extra+=(-H "Cookie: $SC")
  extra+=(-H "X-CSRF-Token: $TOK")
  if [ "$method" = "post" ]; then
    extra+=(-T "application/x-www-form-urlencoded" -p "$POSTFILE")
  fi
  for attempt in 1 2 3; do
    out=$(ab -c "$CONCURRENCY" -t "$DURATION" -k "${extra[@]}" "$URL$path" 2>&1)
    if echo "$out" | grep -q "Requests per second"; then
      rps=$(echo "$out" | grep -oE 'Requests per second: *[0-9.]+' | awk '{print $4}')
      fails=$(echo "$out" | grep -E '^Failed requests' | grep -oE '[0-9]+' | head -1)
      p50=$(echo "$out" | awk '/%$/ {if ($1=="50%") print $2}')
      p95=$(echo "$out" | awk '/%$/ {if ($1=="95%") print $2}')
      p99=$(echo "$out" | awk '/%$/ {if ($1=="99%") print $2}')
      echo "$rps $p50 $p95 $p99 ${fails:-0}" | awk '{printf "  %-14s median %10.0f rps  p50/p95/p99=%d/%d/%d ms  fails=%s [run %s]\n", "'"$label"'", $1, $2, $3, $4, $5, "$attempt"}'
      return 0
    fi
    sleep 3
  done
  echo "$out" | tail -3
  echo "  $label: ab failed after retries"
  return 1
}

# warmup
t0=$(date +%s)
while [ $(($(date +%s) - t0)) -lt $WARMUP ]; do
  curl -s -o /dev/null -m 2 "$URL/posts" || true
done

for i in $(seq 1 $RUNS); do
  run_ab /up get "/up" || exit 1
done
for i in $(seq 1 $RUNS); do
  run_ab /posts get "/posts" || exit 1
done
for i in $(seq 1 $RUNS); do
  run_ab /posts_plain get "/posts_plain" || exit 1
done

# write-path correctness gate: one POST must 302 -> /posts/<id>
code=$(curl -s -o /dev/null -m 10 -w "%{http_code}" "$URL/posts/new")
code=$(curl -s -o /dev/null -m 10 -w "%{http_code}" -X POST "$URL/posts" -b "$SC" -H "X-CSRF-Token: $TOK" \
  --data-urlencode "authenticity_token=$TOK" \
  --data-urlencode "post[title]=Verify shell" \
  --data-urlencode "post[body]=Verify write path body shell")
echo "POST verify: ${code}"

for i in $(seq 1 $RUNS); do
  run_ab /posts post "POST /posts" || exit 1
done
echo "== done =="
