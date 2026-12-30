#!/bin/bash
# BENCH-WORKAROUND lane harness: the roundhouse/Spinel PostgreSQL binary
# (out/spinel_pg/build/bin/blog). Same 4-endpoint protocol as
# bench/bench.rb: /up, GET /posts, GET /posts_plain, POST /posts — with the
# POST carried by a REAL signed-in session (bcrypt sign-in against the
# seeded user), matching the Rails-side control's write semantics.
#
# Usage: BENCH_DURATION=20 BENCH_RUNS=3 BENCH_CONCURRENCY=64 \
#          BENCH_WARMUP=5 BENCH_USER=signin@test.com BENCH_PASSWORD=password123 \
#          ./bench_spinel_pg.sh [PORT] [DATABASE_URL]

PORT=${1:-3031}
DATABASE_URL=${2:-postgres://dev@127.0.0.1:5432/ractor_rails_shim_test_app_pg}
DURATION=${BENCH_DURATION:-20}
RUNS=${BENCH_RUNS:-3}
CONCURRENCY=${BENCH_CONCURRENCY:-64}
WARMUP=${BENCH_WARMUP:-5}
USER_EMAIL=${BENCH_USER:-signin@test.com}
USER_PASSWORD=${BENCH_PASSWORD:-password123}
OUT="bench/results"
mkdir -p "$OUT"

URL="http://127.0.0.1:$PORT"
JAR="$OUT/spinel_pg_session_cookies"

echo "== spinel PG binary bench (port $PORT, ${RUNS} runs × ${DURATION}s ab -c ${CONCURRENCY}) =="

# wait ready
CODE=""
for i in $(seq 1 30); do
  CODE=$(curl -s -o /dev/null -m 2 -w "%{http_code}" "$URL/up" || true)
  [ "$CODE" = "200" ] && break
  sleep 1
done
[ "$CODE" = "200" ] || { echo "server on :$PORT not ready"; exit 1; }

# --- sign in: GET /sign_in (token + cookies), then POST the credentials.
# A 302 means the sign-in rounded through bcrypt and set the session.
TOK_IN=$(curl -s -c "$JAR" "$URL/sign_in" | grep -o 'name="authenticity_token" value="[^"]*"' | head -1 | sed 's/.*value="//; s/"$//')
SIGN_CODE=$(curl -s -b "$JAR" -c "$JAR" -o /dev/null -w "%{http_code}" -X POST "$URL/sign_in" \
  --data-urlencode "authenticity_token=$TOK_IN" \
  --data-urlencode "user[email]=$USER_EMAIL" \
  --data-urlencode "user[password]=$USER_PASSWORD")
[ "$SIGN_CODE" = "302" ] || { echo "sign-in failed ($SIGN_CODE)"; exit 1; }

# --- CSRF token for the write path, from the signed-in session
TOK=$(curl -s -b "$JAR" -c "$JAR" "$URL/posts/new" | grep -o 'name="authenticity_token" value="[^"]*"' | head -1 | sed 's/.*value="//; s/"$//')
# The signed session cookie was set on the POST /sign_in response: read it
# from the cookie jar (Netscape format), not from a later response.
# jar lines can start `#HttpOnly_` — strip the flag prefix before parse
# jar lines may be flagged `#HttpOnly_` — strip that prefix, then parse the
# tab-separated Netscape fields (name = field 6, value = field 7).
SESSION_ROW=$(grep "_full_test_app_session" "$JAR" | head -1 | sed 's/^#HttpOnly_//')
COOKIE=$(echo "$SESSION_ROW" | awk '{print $6"="$7}')
echo "token: ${TOK:0:12}… cookie: ${COOKIE:0:24}…"

POSTFILE="$OUT/spinel_pg_post_payload.txt"
printf 'authenticity_token=%s&post%%5Btitle%%5D=Spinel+Bench&post%%5Bbody%%5D=Benchmark+write+path+body+through+the+spinel+pg+driver' "$TOK" > "$POSTFILE"

run_ab() { # path method label
  local path="$1" method="$2" label="$3" extra=() out rps fails p50 p95 p99 attempt
  extra+=(-H "Cookie: $COOKIE")
  if [ "$method" = "post" ]; then
    extra+=(-p "$POSTFILE" -T "application/x-www-form-urlencoded")
  fi
  out="$OUT/spinel_pg_${label}.json"
  for attempt in 1 2 3; do
    if ab -c "$CONCURRENCY" -t "$DURATION" -k "${extra[@]}" "$URL$path" > "$out" 2>/dev/null; then
      break
    fi
  done
  rps=$(grep 'Requests per second' "$out" | awk '{print $4}')
  fails=$(grep -c '^<\|Non-2xx' "$out" || true)
  non2xx=$(awk '/Failed requests:/ {show=1; next} show && /Non-2xx/ {print $1; exit}' "$out")
  p50=$(awk '/50%/ {print $2}' "$out" | head -1)
  p95=$(awk '/95%/ {print $2}' "$out" | head -1)
  p99=$(awk '/99%/ {print $2}' "$out" | head -1)
  printf "%-14s %10s rps  %-8s fail-redirs  %-8s non-2xx  p50=%sms p95=%sms p99=%sms\n" \
    "$label" "$rps" "${fails:-0}" "${non2xx:-0}" "$p50" "$p95" "$p99"
  echo "$rps $non2xx $p50 $p95 $p99" >> "$OUT/spinel_pg_raw_${label}.txt"
}

: > "$OUT/spinel_pg_summary.txt"
# Protocol shaped after bench/bench.rb's control: every GET endpoint takes its
# full run set FIRST (a small clean DB), then the POST storm runs — the same
# row-growth conditions the control's POST lane saw.
for i in $(seq 1 "$RUNS"); do
  echo "-- run $i (get)"
  run_ab "/up" get up
  run_ab "/posts" get posts
  run_ab "/posts_plain" get posts_plain
done
for i in $(seq 1 "$RUNS"); do
  echo "-- run $i (post)"
  run_ab "/posts" post posts_post
done

echo "=== median of runs ==="
for label in up posts posts_plain posts_post; do
  awk '$1 != "" && prev != $1 { v[$1] = v[$1] ? (v[$1] + 0) : 0; lines[$1] = lines[$1] $0 "\n"; n[$1]++ } { prev = $1 } END { for (k in lines) print lines[k] }' "$OUT/spinel_pg_raw_${label}.txt" 2>/dev/null | head -"$RUNS"
done
