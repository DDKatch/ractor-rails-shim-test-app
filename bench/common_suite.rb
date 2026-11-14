#!/usr/bin/env ruby
# frozen_string_literal: true

# Common-surface suite: the ONE test suite that runs against EVERY serving
# app in the benchmark matrix — MRI (kino/puma/falcon), JRuby (puma), and the
# roundhouse/Spinel AOT build (out/spinel_pg/build/bin/blog) — by driving the
# server over plain HTTP instead of mounting it in-process (Capybara's
# external-server pattern, minus capybara: stdlib + minitest only, so the
# same file gates environments that don't ship the test toolchain).
#
#   ruby bench/common_suite.rb http://127.0.0.1:3230
#
# Coverage is the INTERSECTION of the served surfaces (the spinel build prunes
# everything outside the benchmark surface — see BENCHMARKS_SPINEL.md's
# workarounds ledger), so this is intentionally NOT the app's full 154-run
# feature suite; that stays MRI-only (`bin/rails test`) and JRuby runs it
# minus system tests. Each test asserts only behavior verified identical
# across all three (probed live 2026-11-14):
#
#   /up 200 · anonymous GET /posts + /posts_plain 200 · anonymous
#   GET /posts/new redirects (authenticate_user!) · sign-in (302 + session
#   cookie; Devise /users/sign_in on Rails, the build's hand-rolled
#   /sign_in on spinel — autodetected) · authenticated GET /posts/new 200
#   with CSRF token · valid POST /posts -> 302 /posts/<id> · the created
#   post renders on show + index · short-body POST -> 422 (validations run
#   in the AOT build too).
#
# Exit code: 0 green, 1 red. bench/bench_matrix.rb runs this as a preflight
# before measuring each scenario (BENCH_MATRIX_SKIP_TESTS=1 to bypass).

require "minitest/autorun"
require "net/http"
require "uri"

BASE_URL = ARGV[0] || ENV["COMMON_SUITE_URL"] || "http://127.0.0.1:3230"
URI_ = URI.parse(BASE_URL)

class CommonSurfaceSuite < Minitest::Test
  # --- tiny cookie-aware HTTP client ---------------------------------------
  def get(path, headers = {})
    req = Net::HTTP::Get.new(path)
    req["Cookie"] = @cookie if @cookie
    headers.each { |k, v| req[k] = v }
    res = http.request(req)
    adopt_cookies(res)
    res
  end

  def post(path, form, headers = {})
    req = Net::HTTP::Post.new(path)
    req["Cookie"] = @cookie if @cookie
    headers.each { |k, v| req[k] = v }
    req.set_form_data(form)
    res = http.request(req)
    adopt_cookies(res)
    res
  end

  def http
    @http ||= Net::HTTP.new(URI_.host, URI_.port)
  end

  # Rails rotates the session on sign-in and on some GETs; a one-shot cookie
  # goes stale, so re-adopt Set-Cookie on every response (like a jar).
  def adopt_cookies(res)
    set = res.get_fields("set-cookie") || [res["set-cookie"]].compact
    row = set.map { |c| c.split(";").first.strip }
             .find { |c| c.include?("session") } || set.map { |c| c.split(";").first.strip }.first
    @cookie = row if row
  end

  def csrf_token_from(body)
    body[/<meta name="csrf-token" content="([^"]*)"/i, 1] ||
      body[/name="authenticity_token"[^>]*value="([^"]*)"/i, 1] ||
      body[/value="([^"]*)"[^>]*name="authenticity_token"/i, 1]
  end

  # Rails: Devise /users/sign_in; the spinel build: hand-rolled /sign_in.
  def signin_path
    @signin_path ||= ["/users/sign_in", "/sign_in"].find do |p|
      (get(p).code.to_i == 200)
    end
    flunk "no sign-in surface found (tried /users/sign_in, /sign_in)" unless @signin_path
    @signin_path
  end

  # Two seeded variants of the benchmark user exist: the Rails harness
  # user (bench.rb's ensure_user -> Devise digest of "password") and the
  # spinel seed (bench/seed_spinel_pg.sql -> bcrypt digest of "password123").
  # A failed sign-in surfaces as 422 (Devise FailureApp#recall re-renders
  # the form and rewrites the status to responder.error_status), so the
  # suite re-dances per password until one redirects.
  SUITE_PASSWORDS = (ENV["COMMON_SUITE_PASSWORDS"]&.split(",") ||
                     ["password", "password123"]).freeze

  def sign_in
    res2 = nil
    SUITE_PASSWORDS.each do |pw|
      res = get(signin_path)
      token = csrf_token_from(res.body)
      flunk "no sign-in CSRF token on #{signin_path}" unless token
      res2 = post(signin_path, "authenticity_token" => token,
                              "user[email]" => "signin@test.com",
                              "user[password]" => pw)
      # Devise 5.0 redirects the successful sign-in POST with 303 (See Other,
      # responder.redirect_status); the spinel build answers 302.
      break if res2.code.start_with?("3")
    end
    assert_includes %w[302 303], res2.code,
                 "sign-in POST did not redirect (got #{res2.code}; tried #{SUITE_PASSWORDS.join(', ')})"
    res2
  end

  # --- the common surface ---------------------------------------------------

  def test_01_up_serves_200
    assert_equal "200", get("/up").code
  end

  def test_02_anonymous_index_serves_200
    res = get("/posts")
    assert_equal "200", res.code
    assert_includes res.body, "<h1", "index should render the page heading"
  end

  def test_03_anonymous_posts_plain_serves_200
    res = get("/posts_plain")
    assert_equal "200", res.code
    assert_includes res.body, "<h1"
  end

  def test_04_anonymous_new_post_redirects_to_sign_in
    res = get("/posts/new")
    assert_equal "302", res.code,
      "anonymous GET /posts/new must be gated by authenticate_user!"
  end

  def test_05_sign_in_lands_302_and_sets_session
    res = sign_in
    assert @cookie&.include?("session"),
      "sign-in response must set a session cookie (Set-Cookie: #{res['set-cookie'].inspect})"
  end

  def test_06_authenticated_new_post_serves_form_with_csrf
    sign_in
    res = get("/posts/new")
    assert_equal "200", res.code
    assert csrf_token_from(res.body), "create form must carry a CSRF token"
  end

  def test_07_valid_create_redirects_to_the_post
    sign_in
    res = get("/posts/new")
    token = csrf_token_from(res.body)
    flunk "no create-form CSRF token" unless token
    created = post("/posts", "authenticity_token" => token,
                             "post[title]" => "Common suite post",
                             "post[body]" => "A body comfortably longer than the ten-character minimum.")
    assert_equal "302", created.code
    assert_match %r{/posts/\d+\z}, created["location"].to_s,
      "create must redirect to the new post's show page"
    @created_path = created["location"]
  end

  # The listing endpoints paginate (index: Kaminari 10/page; index_plain:
  # Post.recent.limit(10).offset((page-1)*10)), so a freshly created post
  # may land on a later page (the spinel seed loads 50 posts). Walk the
  # pages until the post's titleized title shows up.
  def listing_contains?(path, title)
    1.upto(60) do |page|
      sep = path.include?("?") ? "&" : "?"
      body = get("#{path}#{sep}page=#{page}").body.to_s
      return true if body.include?(title)
      return false if page > 1 && body.empty?
    end
    false
  end

  def test_08_created_post_renders_on_show_and_plain_listing
    test_07_valid_create_redirects_to_the_post
    id = @created_path[/\/posts\/(\d+)\z/, 1]
    # The app titleizes titles on save (Post#normalize_title — faithfully
    # emitted in the spinel build too), so assert the normalized title and
    # the verbatim body.
    expected_title = "Common suite post".split.map(&:capitalize).join(" ")
    show = get("/posts/#{id}")
    assert_equal "200", show.code
    assert_includes show.body, expected_title
    assert_includes show.body, "comfortably longer"
    assert listing_contains?("/posts_plain", expected_title),
      "the created post must be reachable through the posts_plain listing"
    assert listing_contains?("/posts", expected_title),
      "the created post must be reachable through the paginated index"
  end

  def test_09_validation_rejects_a_short_body
    sign_in
    res = get("/posts/new")
    token = csrf_token_from(res.body)
    flunk "no create-form CSRF token" unless token
    rejected = post("/posts", "authenticity_token" => token,
                              "post[title]" => "Too short",
                              "post[body]" => "short")
    assert_equal "422", rejected.code,
      "a body under the length minimum must be rejected (got #{rejected.code})"
  end
end
