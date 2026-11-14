#!/bin/bash
# Smoke gate for the roundhouse/Spinel PostgreSQL build (BENCHMARKS_SPINEL.md
# build lane). The AOT tree carries no app test suite (test/ is pruned by the
# transpile; out/spinel_pg/e2e is the roundhouse demo archive's Playwright
# suite, not this app's), so the documented "is the build green" check is the
# benchmark surface itself — boot, then verify:
#
#   1. /up and GET /posts_plain serve 200 to an anonymous client
#   2. GET /sign_in renders the CSRF input; POST /sign_in lands 302 (bcrypt)
#   3. GET /posts/new renders the create form with a CSRF token
#   4. one verified POST /posts lands 302 -> /posts/<id>
#   5. the row persisted in the dedicated spinel-pg database
#
# Usage:  bash bench/spinel_smoke.sh [PORT]   (default 3031; exit 0 = GREEN)
# Assumes the build exists: out/spinel_pg/build/bin/blog (see
# BENCHMARKS_SPINEL.md for the build lane).

set -u
cd "$(dirname "$0")/.." || exit 1

PORT=${1:-3031}
BIN="out/spinel_pg/build/bin/blog"
DB="ractor_rails_shim_test_app_pg"
DB_URL="postgres://dev@127.0.0.1:5432/$DB"
URL="http://127.0.0.1:$PORT"
JAR="$(mktemp)"
PSQL_URL="postgresql://dev@127.0.0.1/$DB"

[ -x "$BIN" ] || { echo "spinel smoke: RED — no binary at $BIN (build it first, see BENCHMARKS_SPINEL.md)"; exit 1; }

fail() { echo "spinel smoke: RED — $1"; kill "$SERVER_PID" 2>/dev/null; exit 1; }

# 0. idempotent seed (schema rows for the benchmark surface)
psql "$PSQL_URL" -q -f bench/seed_spinel_pg.sql || fail "seed failed"

RAILS_ENV=production SECRET_KEY_BASE=dummy PORT=$PORT DATABASE_URL=$DB_URL \
  "$BIN" > /tmp/spinel_smoke_server.log 2>&1 &
SERVER_PID=$!
trap 'kill $SERVER_PID 2>/dev/null' EXIT

CODE=""
for _ in $(seq 1 30); do
  CODE=$(curl -s -o /dev/null -m 2 -w "%{http_code}" "$URL/up" || true)
  [ "$CODE" = "200" ] && break
  sleep 1
done
[ "$CODE" = "200" ] || fail "server on :$PORT not ready (last code: ${CODE:-none})"
echo "  /up 200"

CODE=$(curl -s -o /dev/null -w "%{http_code}" "$URL/posts_plain")
[ "$CODE" = "200" ] || fail "GET /posts_plain (anonymous) -> $CODE"
echo "  GET /posts_plain 200 (anonymous)"

TOK_IN=$(curl -s -c "$JAR" "$URL/sign_in" | grep -o 'name="authenticity_token" value="[^"]*"' | head -1 | sed 's/.*value="//; s/"$//')
[ -n "$TOK_IN" ] || fail "no sign-in CSRF token"
SIGN=$(curl -s -b "$JAR" -c "$JAR" -o /dev/null -w "%{http_code}" -X POST "$URL/sign_in" \
  --data-urlencode "authenticity_token=$TOK_IN" \
  --data-urlencode "user[email]=signin@test.com" \
  --data-urlencode "user[password]=password123")
[ "$SIGN" = "302" ] || fail "POST /sign_in -> $SIGN (bcrypt sign-in gate)"
echo "  POST /sign_in 302 (bcrypt session)"

TOK=$(curl -s -b "$JAR" "$URL/posts/new" | grep -o 'name="authenticity_token" value="[^"]*"' | head -1 | sed 's/.*value="//; s/"$//')
[ -n "$TOK" ] || fail "no create-form CSRF token"
CODE=$(curl -s -b "$JAR" -o /dev/null -w "%{http_code}" "$URL/posts/new")
[ "$CODE" = "200" ] || fail "GET /posts/new -> $CODE"
echo "  GET /posts/new 200 (CSRF token present)"

LOC=$(curl -s -b "$JAR" -o /dev/null -w "%{http_code} %{redirect_url}" -X POST "$URL/posts" \
  --data-urlencode "authenticity_token=$TOK" \
  --data-urlencode "post[title]=Smoke" \
  --data-urlencode "post[body]=Spinel smoke write path body (ten characters+)")
echo "$LOC" | grep -q "^302 .*posts/[0-9]*$" || fail "POST /posts -> $LOC (expected 302 -> /posts/<id>)"
echo "  POST /posts 302 -> $(echo "$LOC" | sed 's/.*posts/posts/')"

COUNT=$(psql "$PSQL_URL" -qtA -c "SELECT count(*) FROM posts WHERE title = 'Smoke';")
[ "$COUNT" -ge 1 ] || fail "write did not persist (count=$COUNT)"
echo "  row persisted (count=$COUNT)"

kill "$SERVER_PID" 2>/dev/null
# leave the db in the documented state
psql "$PSQL_URL" -q -c "DELETE FROM posts WHERE title = 'Smoke';"
echo "spinel smoke: GREEN"
