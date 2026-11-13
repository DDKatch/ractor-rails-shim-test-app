# Rails Features Audit — 80% Project Coverage

Goal: verify every core Rails feature that **80%+ of production Rails apps** actually
uses, exercise it end-to-end, and record what works vs what breaks under the
ractor-rails-shim. The audit ran on Ruby 4.0.6 / Rails 8.1.3; the app now
serves on Ruby 4.0.7 / Rails 8.1.3.1 (see the app README's benchmark section).

Last updated: 2026-10-22 (row 90 worker-verified — around_action wrap replay in workers via the shim's new SymbolicTransport#around + wrap-chain Registry#replay; ⛔ count drops to 1)

**Tally: ✅ 143/144 · 🔲 0 · ⛔ 1 · ❌ 0** — keep this line and the Summary table in sync with every row flip.

## Feature matrix

| #  | Category              | Feature                            | Status         | Notes |
|----|-----------------------|------------------------------------|----------------|-------|
| 1  | **Active Record**     | Validations (`validates :x, presence:`) | ✅ Done (qualified) | main: post_test, category_test, comment_test, user_test. WORKERS: the shim's callback registry captures validator-object filters as shareable descriptors and replays them (`validates`/`validates_with`/`validate :sym`, `on:`/`except_on:` context-gated) — kino `/features/validations_probe`: invalid → `valid?` false with errors on `:body`, valid → true (before the fix workers returned true with ZERO errors). Qualified: callbacks whose `if:`/`unless:` hold unresolvable Procs are skipped in workers (fail-safe, e.g. the AR encryption guard) and raw `__callbacks[:validate]` reads stay empty (replay-based) |
| 2  |                       | Associations (`has_many` / `belongs_to`) | ✅ Done | Post has_many comments; User has_one_attached :avatar |
| 3  |                       | Callbacks (`before_save`, `after_create`) | ✅ Done | Post after_create; User after_create_commit |
| 4  |                       | Scopes (named, lambda)             | ✅ Done | Post.published, by_author; Category.popular |
| 5  |                       | Query interface (where, order, joins, includes) | ✅ Done | All controller tests use query interface |
| 6  |                       | Transactions                        | ✅ Done | PostsController create/update use transactions |
| 7  |                       | Migrations (add_column, add_index) | ✅ Done | 7 migrations created and run successfully |
| 8  | **Action Controller** | Filters (`before_action`, `after_action`) | ✅ Done | PostsController, CategoriesController |
| 9  |                       | Strong params (`require`/`permit`) | ✅ Done | All controllers use strong params |
| 10 |                       | Flash messages                      | ✅ Done | Layout renders flash_messages helper |
| 11 |                       | Session handling                    | ✅ Done | Devise integration |
| 12 |                       | Cookie handling                     | ✅ Done | Session cookies via Devise |
| 13 |                       | Rescue from errors (`rescue_from`)  | ✅ Done | ApplicationController rescue_from RecordNotFound, InvalidAuthenticityToken |
| 14 |                       | JSON API responses                  | ✅ Done | Api::PostsController returns JSON |
| 15 |                       | Streaming (`stream_from`)           | ✅ Done | ChatChannel has stream_from |
| 16  |                       | Send file / data                    | ✅ Done | `DownloadsController` — `send_data` (CSV of all posts) + `send_file` (report rendered to `tmp/`); `downloads_controller_test.rb` |
| 17 |                       | Before/after filters (ordering)     | ✅ Done | PostsController has set_post before_action |
| 18 |                       | Action filters (verify_authenticity_token) | ✅ Done | CSRF protection verified |
| 19 | **Action View**       | Partials                            | ✅ Done | _post, _form, _category, _comment partials |
| 20 |                       | Helpers (module helpers)            | ✅ Done | ApplicationHelper, PostsHelper, CategoriesHelper |
| 21 |                       | Form helpers (`form_with`, `form_for`) | ✅ Done | Posts, Categories views use form_with |
| 22 |                       | Date/time helpers                   | ✅ Done | time_ago helper in ApplicationHelper |
| 23  |                       | Number helpers                      | ✅ Done | `formatted_count` / `formatted_currency` / `formatted_percentage` in ApplicationHelper, rendered in `posts/index`; NOTE: `en.yml` was missing the `number.format` section, which made every number helper raise `TypeError` (Rails 8.1 merges `number.format` into each namespace's options) — completed the standard section |
| 24 |                       | URL helpers                         | ✅ Done | Routes generate correct paths |
| 25 | **Layouts & Views**   | Application layout                  | ✅ Done | layouts/application.html.erb |
| 26 |                       | Yield + content_for                | ✅ Done | Layout yields to views |
| 27 |                       | layouts[:mailer]                    | ✅ Done | UserMailer uses mailer layout |
| 28 | **Active Job**        | perform_later / perform_now         | ✅ Done | WelcomeJob performs_later in test |
| 29 |                       | Job queue adapters (inline/async)   | ✅ Done | test adapter runs inline |
| 30 |                       | Callbacks (before/after perform)    | ✅ Done | WelcomeJob has before_perform, after_perform |
| 31 | **Action Mailer**     | Delivering emails                   | ✅ Done | UserMailer.welcome_email.deliver_now |
| 32  |                       | Mailer previews                     | ✅ Done | `test/mailers/previews/user_mailer_preview.rb` (3 previews, fall back to unsaved records when the DB is empty); served by `/rails/mailers` in dev |
| 33  |                       | Attachments                         | ✅ Done | `UserMailer.report_email` attaches a posts CSV; asserted filename/mime/content |
| 34  |                       | Multiple recipients (CC/BCC)        | ✅ Done | Same `report_email` sets `cc:` + `bcc:` |
| 35 | **Action Cable**      | Channels                            | ✅ Done | ChatChannel subscribes to room_<id> |
| 36 |                       | WebSocket connections               | ✅ Done | ApplicationCable::Connection verified |
| 37 |                       | Broadcasting                        | ✅ Done | ChatChannel broadcasts_to |
| 38 | **Active Storage**    | File uploads (has_one_attached)     | ✅ Done | User has_one_attached :avatar (disk service) |
| 39  |                       | Variants (image processing)         | ✅ Done | `User#avatar_thumbnail` (`resize_to_limit: [100,100]`, mini_magick processor); fixture PNG in `test/fixtures/files/`; variant record asserted |
| 40  |                       | Direct uploads                      | ✅ Done (server side) | `POST /rails/active_storage/direct_uploads` mints the signed upload URL + `Blob.create_before_direct_upload!` asserted. The JS client is NOT wired (the layout ships no javascript tags) — wire it before testing real browser flows |
| 41 |                       | Blob / attachment lifecycle         | ✅ Done | User avatar attach/detach works |
| 42 | **I18n**              | Translations (t / l / localize)     | ✅ Done | config/locales/en.yml with full translations |
| 43 |                       | Pluralization                       | ✅ Done | en.messages.count defined |
| 44 |                       | Locale switching                    | ✅ Done | Locale available in I18n config |
| 45  | **Caching**           | Fragment caching                    | ✅ Done | `posts/index` (outer key: search term + page + `Post.maximum(:updated_at)`) + `posts/show` body; test env uses `:memory_store` + `perform_caching = true`; the kino now runs the real `:solid_cache_store` (TODO #27) |
| 46  |                       | Russian doll caching                | ✅ Done | Inner `cache post` / `cache comment` fragments nested in the outer ones; comment fragments survive a post bust while busted outer fragments re-render (asserted via cache instrumentation events) |
| 47  |                       | Low-level caching (Rails.cache)     | ✅ Done | `Rails.cache.fetch("posts/index/total_count", expires_in: 1.minute)` in `PostsController#index` — works in worker Ractors too (see shim fixes below); kino `/solid_cache_probe`: worker-side miss+hit persists and reads back a `solid_cache_entries` row (TODO #27) |
| 48  |                       | Sweepers / cache invalidation       | ✅ Done (replacement) | Rails 8 removed `ActionController::Sweeper`; invalidation is touch-based — `Comment belongs_to :post, touch: true` bumps `post.updated_at`, part of the post cache_key and the index fragment key (asserted) |
| 49 | **Security**          | CSRF protection                     | ✅ Done | Ractor test verifies token |
| 50 |                       | XSS sanitization (sanitize / simple_format) | ⛔ Unsupported | Nokogiri-backed `sanitize`/`simple_format` are **unusable in worker Ractors** (ractor-unsafe C method — see shim `COMPATIBILITY.md`); must be avoided in worker-rendered views. App works around it: `posts/show` renders `@post.body` escaped via ERB + `whitespace-pre-wrap` (XSS-safe, no Nokogiri in workers) — see "Living without Nokogiri (#50)" below for the full pattern + advice. |
| 51 |                       | SQL injection prevention            | ✅ Done | Uses parameterized queries |
| 52 |                       | Parameter filtering (filter_parameters) | ✅ Done | Initializer configures filter |
| 53 |                       | Content Security Policy             | ✅ Done | Initializer sets CSP headers |
| 54 | **Testing**           | Minitest / integration tests        | ✅ Done | 63 tests pass (individual files) |
| 55 |                       | Fixtures / factories                | ✅ Done | fixtures.yml with posts, users, categories, comments |
| 56  | **Testing**           | System tests                        | ✅ Done | `test/system/posts_system_test.rb` (capybara, `driven_by :rack_test` — no browser needed); capybara + selenium-webdriver added to the Gemfile |
| 57  | **Other**             | Rake tasks                          | ✅ Done | `lib/tasks/posts.rake` (`posts:stats`, `posts:recount_comments`); invoked in tests via `Rake::Task[...]` |
| 58  |                       | Generators                          | ✅ Done | `Rails::Generators.invoke("helper", ...)` run into a sandboxed `tmp/generator_audit` destination in `test/generators/` |
| 59  |                       | Console helpers                     | ✅ Done | `lib/console_helpers.rb` (`app_stats`, `make_user`, `make_post`), included into `Object` from the `console` hook in `config/application.rb` |
| 60 |                       | Asset pipeline (propshaft)          | ✅ Done | Propshaft configured |

### Rows 61–144 — full Rails-guides sweep (added 2026-10-06)

Second pass over the full Rails guides (Active Record deep toolkit, remaining
controller/view helpers, Action Mailbox, Action Text, the Solid stack, Active
Support subsystems, config/security/testing/CLI). Existing rows 1–60 are
unchanged. See `TODO.md` for the check / implement / test plan behind every
🔲 row.

| #  | Category              | Feature                            | Status         | Notes |
|----|-----------------------|------------------------------------|----------------|-------|
| 61 | **Active Record**     | CRUD + finder basics (create / find / find_by / update / destroy) | ✅ Done | Every controller + the `:ractor` CRUD flow (create/show/destroy posts & comments from workers) |
| 62 |                       | Batch processing (`find_each` / `in_batches`) | ✅ Done | kino `/features/batch_probe` in a worker: find_each/find_in_batches/in_batches each visit all 16 posts (totals equal Post.count). `posts:stats` now reports a find_each-batched title census; posts:recount_comments already used find_each |
| 63 |                       | Aggregates (`count`/`sum`/`average`/`min`/`max`, `pluck`/`pick`/`ids`, `exists?`) | ✅ Done | post_test (sum/average/minimum/maximum/pluck/pick/ids/exists? incl. empty-scope false) + kino `/features/aggregate_probe` in a worker: same values |
| 64 |                       | Grouping (`group` / `having` / `distinct`) | ✅ Done | post_test (group(:state).count, having COUNT(id) > 0, distinct.count(:title)) + kino `/features/aggregate_probe` in a worker: identical group/having sizes and distinct count |
| 65 |                       | `enum`                              | ✅ Done | kino `/features/enum_probe` in a worker: `state` default casts to `"draft"` through the replayed EnumType (before the fix: raw `0`), `moderated!` + `moderated?`/`draft?` run as real defs (before: "un-shareable Proc" error), `state = :moderated` round-trips (before: `nil`), `Post.states` + `Post.moderated`/`Post.not_draft` scopes query, invalid assignment raises ArgumentError like main. Shim: `_redefine_ar_enum_methods!` (real defs) + `_share_ar_pending_attribute_modifications!` (EnumTypeDecorator replay) |
| 66 |                       | Polymorphic associations            | ✅ Done | kino `/assoc_probe` in a worker: `AuditLog.create!(loggable: post)` persists `loggable_type: "Post"`, `loggable.class` resolves to Post, `action` column round-trips |
| 67 |                       | STI / Delegated types               | ✅ Done (STI) | kino `/assoc_probe` in a worker: `Car.create!` persists the `type` discriminator; `Vehicle.where(type: "Car")` queries through the base class. Delegated types not yet exercised |
| 68 |                       | `has_and_belongs_to_many` / `has_one :through` | ✅ Done (HABTM) | kino `/assoc_probe` in a worker: `post.tags << tag` inserts through the collection (join-row link proven by ids). `has_one :through` not yet exercised |
| 69 |                       | Nested attributes (`accepts_nested_attributes_for`) | ✅ Done | kino `/assoc_probe` in a worker: `Post.create!(comments_attributes: [...])` INSERTs the nested comment (shim: Rails' `define_non_cyclic_method` Procs → real `def` redefinitions; has_one assoc-scope where-values baked for workers) |
| 70 |                       | Counter caches                      | ✅ Done | `Comment belongs_to :post, counter_cache: true`; `posts:recount_comments` repairs. kino `/assoc_probe` now asserts `comments_count == 1` after the nested-attributes create IN A WORKER |
| 71 |                       | Optimistic locking (`lock_version`) | ✅ Done | Migration adds `lock_version` (default 0) to Post — Rails enables locking automatically. `active_record_toolkit_test` (main) + kino `/features/optimistic_lock_probe` in a worker: two copies of a dedicated probe row, the winning save bumps `lock_version` 0→1, the stale save raises `ActiveRecord::StaleObjectError` and leaves the row untouched; stale-destroy also raises (row cleaned up via a fresh copy) |
| 72 |                       | Pessimistic locking (`with_lock`)   | ✅ Done | `active_record_toolkit_test` (main): `Post.lock.to_sql` carries `FOR UPDATE`; `with_lock` transaction updates the row. kino `/features/pessimistic_lock_probe` in a worker: `with_lock` round-trip (dedicated probe row, update inside the held lock, cleanup) + the same `FOR UPDATE` SQL check |
| 73 |                       | Dirty tracking (`changed?`, `changes`, `saved_changes`) | ✅ Done | comment_test (new/changed/saved lifecycle: `changed?`, `changes` pair, `title_was`, post-save `saved_changes`) + kino `/features/dirty_probe` in a worker: identical values through mutation → save (instance-level state, no shim changes needed) |
| 74 |                       | `normalizes` (Rails 7.1)            | ✅ Done | `User normalizes :email, with: ->(v) { v.strip.downcase }`. `user_test` (main): `normalize_value_for` + instance assignment. kino `/features/normalizes_probe` in a worker: the normalizer Proc rides inside the attribute's `NormalizedValueType` and is called from the worker (same shareability class as scope lambdas). Shim fix: `SerializeCastValue::ClassMethods#serialize_cast_value_compatible?` falls back to a `method_defined?(sym, false)` ancestor scan in workers — DelegateClass-built type classes carry main-Ractor Proc-body delegators, and Ruby 4 refuses `instance_method`/`instance_methods` on them cross-Ractor |
| 75 |                       | `signed_id` / `find_signed` / `token_for` | ✅ Done | kino `/features/signed_id_probe` in a worker: `signed_id(expires_in:)` → `find_signed` round-trip, garbage signature → `nil` for `find_signed` and `InvalidSignature` raised for `find_signed!` (was implicit via ActiveStorage; now explicit). Required the shim 0.4.2 fix: main pre-warms the lazily-built `active_record/signed_id` verifier codec so workers hit the frozen `@codecs` cache (its rotation/secret-generator Procs are NoOpProcs post-freeze), plus a fully-qualified `SERIALIZERS` lookup, shareable stdlib-JSON default-option ivars, and a digest-length memo patch |
| 76 |                       | `insert_all` / `upsert_all`         | ✅ Done | kino `/features/bulk_probe` in a worker: `insert_all!` of 3 tags, `upsert_all(unique_by: :name)` updates instead of duplicating, duplicate bulk INSERT raises `RecordNotUnique` (run inside a savepoint so a transactional caller is not poisoned). No shim changes needed |
| 77 |                       | Async queries (`load_async`)        | ✅ Done | kino `/features/load_async_probe` in a worker: `Post.order(:id).load_async` rides the per-Ractor executor (Concurrent futures — same Thread-in-Ractor class as the async job adapter) and materializes the committed rows; `rel.loaded?` true after `to_a`. Main-mode coverage in `association_toolkit_test` (commits for real — the async executor's connection can't see transactional-test rows) |
| 78 |                       | `default_scope` / `unscoped`        | ✅ Done | `Category default_scope { order(:name) }` (ORDER-based — safe for existing callers). kino `/features/default_scope_probe` in a worker: two dedicated rows created zulu-first so name order (default scope) and id order (unscoped) disagree — the scope is applied on worker-side reads and removed by `unscoped`. Main-mode coverage in `category_test` |
| 79 |                       | `strict_loading`                    | ✅ Done | kino `/features/strict_loading_probe` in a worker: a `Post.strict_loading` record raises `ActiveRecord::StrictLoadingViolationError` on a lazy `comments` load, `includes`-preloaded associations stay readable, non-strict records keep lazy loading. Main-mode coverage in `association_toolkit_test` |
| 80 |                       | Composite primary keys              | ✅ Done | `region_stats` with PK `(region, year)` (no synthetic id; migration gotcha: `id: false` + composite `primary_key:` silently drops the PK — the array alone suffices). `RegionStat` declares `self.primary_key = [:region, :year]`. `region_stat_test` (main): create, tuple find (`["EU", 2026]`), PK-routed update, destroy, `RecordNotUnique` on duplicate PK. kino `/features/composite_pk_probe` in a worker: same exercise |
| 81 |                       | Multiple databases (`connects_to` / `connected_to`) | ✅ Done | Real second database (`ractor_rails_shim_test_app_*_secondary`, `db/secondary_migrate`). `SecondaryRecord` (abstract) declares `connects_to database: { writing: :secondary, reading: :secondary }`; `AuditEntry` lives there. kino `/multi_db_probe` in a worker: writes + re-reads an AuditEntry on the secondary pool, reads the primary (Post.count) in the same request, and switches roles via `SecondaryRecord.connected_to(role: :reading)`. Shim fixes: worker handler now puts the `primary` config (not the last one) on the default shard, registers each named database for both roles, and re-establishes every `connects_to` model's pool from a main-captured snapshot (a lazily autoloaded class in a worker otherwise resolved the PRIMARY config for its own db) |
| 82 |                       | Postgres types (jsonb, arrays, ranges, uuid PK) | ✅ Done | Migration adds jsonb `metadata` (gin index) + string-array `trace_ids` to AuditLog. `audit_log_test` (main): jsonb round-trip + `@>` containment, array round-trip + `ANY()`. kino `/features/audit_archive_probe` in a worker: both queries run worker-side (plus the row-83 jsonb on AuditArchive). Ranges/uuid PK not exercised — single-PK kino |
| 83 |                       | Advanced migrations (reversible, up/down, FKs, check constraints) | ✅ Done | `CreateAuditArchives` migration: `create_table` + `add_foreign_key` + named `add_check_constraint` + an explicit `reversible` block (table COMMENT with direction-specific SQL). `db:rollback STEP=1` reverts clean and re-migrates. `audit_archive_test` (main): FK rejects missing post (`InvalidForeignKey`), check constraint bites with `validate: false`, jsonb containment. kino `/features/audit_archive_probe` in a worker: same FK/jsonb/check exercise |
| 84 |                       | Database tasks (`db:prepare` / `migrate` / `rollback`) | ✅ Done | bin/ci Setup step |
| 85 |                       | Seeds (`db/seeds.rb`)               | ✅ Done | bin/ci Seeds step |
| 86 |                       | `dependent:` options (destroy / delete_all / nullify) | ✅ Done | Cascades asserted in the ractor test (user delete → posts → comments) |
| 87 | **Action Controller** | Request / Response objects (headers, params, `request_id`) | ✅ Done (implicit) | Devise + CSRF flows read request state in workers |
| 88 |                       | Redirects (`redirect_to`)           | ✅ Done | ractor test asserts 302 on `/posts/new` unauth |
| 89 |                       | `head` / custom status responses    | ✅ Done | kino `GET /features/head` in a worker: `head :no_content` → 204 with an empty body |
| 90 |                       | `around_action` callbacks           | ✅ Done | kino `GET /features/around_probe` in a worker: two symbolic `around_action` filters wrap the action in exact ActiveSupport order (`first-enter,second-enter,body,second-exit,first-exit` header transcript) + the outer filter times the wrapped action. Required the shim's new wrap-style `:around` replay (`SymbolicTransport#around` + wrap-chain `Registry#replay`); lambda/Proc around filters remain fail-safe skipped |
| 91 |                       | Conditional GET (`fresh_when` / `stale?`, ETag / Last-Modified) | ✅ Done | kino `GET /features/conditional_get` in a worker: 200 + ETag header; replaying the ETag as If-None-Match → 304 with an empty body |
| 92 |                       | HTTP authentication (basic / digest / token) | ✅ Done (basic) | kino `GET /features/basic_auth` in a worker: no credentials → 401 "HTTP Basic: Access denied."; `Basic base64(audit:secret)` → 200. Shim: halt semantics in the callback replay (`performed?` terminator). Digest/token not yet exercised |
| 93 |                       | Signed / encrypted cookie jars (`cookies.signed` / `.encrypted` / `.permanent`) | ✅ Done | kino `GET /features/cookie_jar` in a worker: `cookies.signed` and `cookies.encrypted` both round-trip (`sig-…` / `enc-…`). `.permanent` is signed+far-expiry, not separately probed |
| 94 |                       | Health endpoint (`/up`)             | ✅ Done | kino `GET /up` in a worker: 200 + rendered health-check HTML |
| 95 |                       | `ActionController::Live` (SSE)      | ✅ Done | kino `GET /features/live_probe` in a worker: a Live action streams two SSE events through `response.stream` (the shim runs streaming actions INLINE in workers — shim a9059bc), stream closed, 200 + both events in the body |
| 96 | **Action View**       | Collection partials (`render @collection`, spacer, locals) | ✅ Done | kino `GET /posts` in a worker: 200 with `render partial: "card", collection: @posts` markup for every post (posts/index → posts/_card) |
| 97 |                       | Custom form builders / `fields_for` / nested forms | ✅ Done | kino `/features/builder_form_probe` in a worker: `form_with builder: LabeledFormBuilder` renders the custom `labeled-field` wrapper markup, and a `fields_for` block on the Post comments association emits nested-attribute names (`post[comments_attributes][0][body]`). Main-mode coverage in `features_controller_test` |
| 98 |                       | `fields_with_errors` wrappers       | ✅ Done | kino `GET /features/form_probe` in a worker renders the `field_with_errors` wrapper around the invalid `:body` field. Required the worker-side validate chain (row 1) plus frozen-safe `ActiveModel::Name` memos: `i18n_keys`/`i18n_scope` now compute without the `||=` memo write on a frozen Name (error-message generation previously raised FrozenError post-freeze) |
| 99 |                       | `date_select` / `collection_select` | ✅ Done | kino `GET /features/form_probe` in a worker: `collection_select` renders `name="post[category_id]"`; `date_select` renders the `(1i)/(2i)/(3i)` year/month/day subfields. Shim: `DateTimeSelector#sec/min/hour/day/month/year` redefined as string-eval'd defs (upstream `define_method(&block)` Procs are uncallable cross-Ractor) |
| 100 |                      | Text helpers (`truncate`, `pluralize`, `highlight`) | ✅ Done | kino `/features/text_helpers_probe` in a worker: truncate/pluralize/excerpt + highlight's plain-gsub path. Two worker notes: TextHelper must be included at boot (a worker-side `include` mutates a shared class → `Ractor::UnsafeError`), and `highlight` runs sanitize (Nokogiri — row 120 ⛔) by default, so the worker probe passes `sanitize: false`; the default-sanitize highlight is main-mode (`text_helpers_audit_test`) |
| 101 |                      | Plain multipart file upload (`file_field` + form encoding) | ✅ Done | kino `POST /features/form_echo` (multipart) in a worker: 200; Rack's multipart parser extracts the text field + the uploaded file (`probe.txt`, 23 bytes, text/plain). Shim: `DelegateClass` `special`-method Procs (incl. `<<`) redefined as real defs |
| 102 |                      | `dom_id` / RecordIdentifier         | ✅ Done | kino `GET /features/dom_id_probe` in a worker: `dom_id(record)`/`dom_class`/`dom_id(new)` all round-trip (pure-Ruby ActionView::RecordIdentifier; included at boot — worker-side include would mutate the shared class) |
| 103 |                      | Localized views (`index.fr.html.erb`) | ✅ Done | kino `GET /features/localized_probe` in a worker: the template lookup picks the `.en` variant (stamped `data-variant="en"`), not the plain fallback |
| 104 |                      | Turbo Frames (server-rendered)      | ✅ Done (server markup) | kino `GET /features/turbo_frame_probe` in a worker: hand-rolled `<turbo-frame>` wrappers (eager collection + lazy `src`) render server-side. App ships no JS and no turbo-rails gem — client-side frame navigation is out of scope |
| 105 |                      | Turbo Streams (server-rendered responses / model broadcasts) | ✅ Done | turbo-rails adopted. Worker probes: `render turbo_stream:` returns `text/vnd.turbo-stream.html` with `<turbo-stream action="append" target=...>` markup; the `.turbo_stream.erb` template handler renders; `broadcast_append_later_to` enqueues `Turbo::Streams::ActionBroadcastJob` from a worker and the `bin/jobs` dispatcher performs it (finished_at + a solid_cable message row). Shim fixes: generic `thread_mattr_accessor` macro patch (Turbo.current_request_id / suppressed_turbo_broadcasts memoized class ivars), turbo_stream renderer re-emitted as a real def, proc layouts routed through a frozen registry (Turbo's conditional frame layout) |
| 106 |                      | Asset helpers (`stylesheet_link_tag` via Propshaft) | ✅ Done | layout ships `stylesheet_link_tag :app` |
| 107 | **Active Job**       | `retry_on` / `discard_on`           | ✅ Done | main: `job_resilience_test` (retry budget exhausted → re-raises, `discard_on` swallows). Worker: kino `/features/job_resilience_probe` — the `retry_on`/`discard_on` rescue-handler declarations are readable from the frozen classes (`["StandardError"]` / `["ArgumentError"]`) |
| 108 |                      | Enqueue options (`wait:`, `wait_until:`, `queue:`, `priority:`) | ✅ Done | main: `assert_enqueued_with(job:, queue: "low")` + future `at`. Worker: kino `/features/job_resilience_probe` — `set(queue: "low", wait: 2.seconds).perform_later` from a worker reflects the queue name and a future `scheduled_at` (required the shim's per-Ractor Concurrent global executors: ScheduledTask's timer/notification constants are unshareable) |
| 109 |                      | Custom argument serializers         | ✅ Done | kino `GET /features/geo_serializer_probe` in a worker: a custom GeoPointSerializer (registered via `ActiveJob::Serializers.add_serializers`) is found in the registry, serialize→deserialize round-trips, and the probe job enqueues with a custom-serialized arg. Required the shim freezer patch for `ActiveJob::Serializers`' class ivars (registry Set + lookup Hash — class-ivar reads from workers now legal post-freeze) |
| 110 |                      | Solid Queue adapter                 | ✅ Done | kino :ractor (prod semantics, `config.active_job.queue_adapter = :solid_queue`): `perform_later` from a WORKER Ractor writes the solid_queue_jobs row; the separate dispatcher process (`bin/jobs`) claims + performs it — job row `finished_at` set and the perform landed the AuditLog marker row. Required 3 shim fixes: queue_adapter now shareable-captured per value, SolidQueue::Batch.migrated? prewarmed, and the execution-models `before_create` block callback re-registered symbolically |
| 111 |                      | Job test helpers (`assert_enqueued_with`, `perform_enqueued_jobs`) | ✅ Done | `welcome_job_test` (assert_enqueued_with + perform_enqueued_jobs) |
| 112 |                      | `perform_now` from a worker         | ✅ Done | `mail_deliver_probe` → `deliver_now` (inline perform) in worker → 200 |
| 113 | **Action Mailer**    | Interceptors & observers            | ✅ Done | main: `mailer_hooks_audit_test` (interceptor mutates the message at delivery time, observer sees the delivered message). Worker: kino `/stats/mail_hooks_probe` — the boot-registered interceptor stamps `X-Audit-Interceptor` during worker-side `deliver_now` (shim snapshots the mail gem's hook registries as frozen hook-name lists; workers resolve and run them). Stateful observer instances that write class ivars stay main-side |
| 114 |                      | Multipart emails (HTML + plain text) | ✅ Done | `report_email` renders both parts |
| 115 |                      | Delivery methods (SMTP settings)    | ✅ Done | kino `/features/config_probe` in a worker: the production delivery shape (`:smtp`, `127.0.0.1:1025`) reads worker-side from `config.action_mailer`, and `UserMailer.welcome_email(...).message` builds a `Mail::Message` worker-side (row-113/116 delivery path already proven). Main test env uses the `:test` adapter (asserted in `features_controller_test`) |
| 116 |                      | Mailer callbacks (`before`/`after_action`) | ✅ Done | main: `mailer_hooks_audit_test` asserts the `after_action`-stamped `X-Audit-Campaign` header. Worker: kino `/stats/mail_hooks_probe` — the same header is stamped on worker-built mail (the callback runs during the worker-side build) |
| 117 | **Action Mailbox**   | Routing + relay ingress             | ✅ Done | `ApplicationMailbox` routes `:all => :inbox`; `InboxMailbox` records a polymorphic `AuditLog`; migration 20261006000008 |
| 118 |                      | `InboundEmail` processing (mail parsing, `bounce`, deliver-to-mailbox) | ✅ Done | `test/mailboxes/inbox_mailbox_test.rb` — `receive_inbound_email_from_mail` routes and processes; `mail` gem (pure Ruby) is off the wall |
| 119 |                      | ActionMailbox test helpers          | ✅ Done | `receive_inbound_email_from_mail` in the mailbox spec (note: `create_inbound_email_from_mail` does NOT route — use the receive_ variant) |
| 120 | **Action Text**      | `has_rich_text` + rich text rendering | ✅ Done (write + read-back; sanitize ⛔ in workers) | `has_rich_text :content` on Post; `test/controllers/rich_text_test.rb` verifies write + sanitize + render in the MAIN ractor. kino worker probes: `update!(content:)` through the ActionText association PERSISTS in a worker (shim: has_one assoc-scope where-values baked + rich-text record build fixed) and the stored content renders back on a later worker request. KNOWN LIMITATION: the sanitize step (Nokogiri) cannot run in workers (row 50), so stored markup renders HTML-escaped instead of as rich markup — render rich HTML only in main |
| 121 |                      | Rich text embeds / direct uploads   | ✅ Done (direct uploads; embed parsing ⛔ in workers) | Worker probes: `rich_text_area` (Trix form helper) renders; the direct-upload endpoint POST /rails/active_storage/direct_uploads creates a blob + signed id + disk URL, the disk PUT stores the bytes, and the blob redirect + service URL round-trip returns them. Embed PARSING (`Content#attachables` / `Attachment#to_html`) hits the permanent Nokogiri wall (row 50) — main-mode only. Shim fixes: SymbolicTransport replays `:initialize`; `has_secure_token` registered symbolically (blob key); blob service_name default + url_helpers prewarmed; `ActiveStorage::SetCurrent` re-registered symbolically |
| 122 | **Action Cable**     | Connection identifiers / rejected connections | ✅ Done (qualified — main-Ractor scope) | Connection objects only exist in the cable server, which kino's `:ractor` mode does not run (HTTP only). Covered in main mode by `test/connections/application_cable_connection_test.rb`: `identified_by :current_user` sets the identifier from the encrypted session cookie, and a connection without it is rejected (`assert_reject_connection`). The WORKER half (broadcast) is verified via row 105 / `/cable_probe` (solid_cable row persisted) |
| 123 |                      | Broadcasts from model callbacks & workers | ✅ Done | kino `GET /cable_probe`: `ActionCable.server.broadcast` inside a worker Ractor persists a `solid_cable_messages` row (shim: per-Ractor cable server + SolidCable configuration). Publish = DB INSERT; client delivery is the main-Ractor poller's concern |
| 124 |                      | Cable adapters (redis / solid_cable) | ✅ Done | `solid_cable` adopted (Rails 8 default stack, no Redis dependency), all envs, primary DB — no `connects_to` (see config/cable.yml for the pool-resolution rationale) |
| 125 | **Active Storage**   | Multiple services / public service  | ✅ Done (qualified) | kino `/storage_probe` in a worker: a second, PUBLIC disk service (`test_public` in config/storage.yml — top-level keys are service names, so it resolves in every env) resolves and routes the blob's upload + `blob.download` round-trip worker-side. Per-blob `service_name` routing; the registry is pre-built before the freeze (a worker-side `fetch` of an un-built service would mutate the frozen Registry). Mirror service not exercised (Disk mirror — optional-low) |
| 126 |                      | Analyzers / `analyze_later`         | ✅ Done (qualified) | kino `/storage_probe` in a worker: `blob.analyze` runs the analyzer chain (text/plain falls through the built-in analyzers to `NullAnalyzer`, which merges `analyzed: true`; Rails 8.1 tracks it in a column) and `blob.analyzed?` flips. Image/video/audio analyzers need native libs (vips/ffmpeg) — not exercised; `analyze_later` from an attachment callback is the row-120 block-callback situation (documented there) |
| 127 |                      | Blob download / proxy streaming     | ✅ Done (qualified) | kino: `blob.download` round-trips from the public disk service in a worker, and the REAL proxy route (`GET /rails/active_storage/blobs/proxy/:signed_id/:filename`) streams 200 + the stored bytes + content type from a worker. Required shim `a9059bc`: workers run streaming actions INLINE (`ActionController::Live`'s pool thread is class-ivar-backed — forbidden in workers — and the thread hop deadlocks `await_commit`), plus a Ractor-aware `Dependencies.interlock` reader and shareable `SPECIAL_KEYS`. Redirect mode (302 to a service URL) not exercised |
| 128 |                      | Encrypted (custom) service          | ✅ Done | kino `/encrypted_storage_probe` in a worker: an app-defined `ActiveStorage::Service::EncryptedDiskService` (AES-256-GCM at rest, IV+tag+ciphertext layout) uploads, the raw on-disk bytes differ from (and exclude) the plaintext, and download decrypts back — round-trip in a worker |
| 129 | **Active Support**   | `CurrentAttributes`                 | ✅ Done | `ApplicationController` sets `Current.request_id` in a before_action; kino `/features/current` in a worker returns it, and a second request gets a DIFFERENT id — per-request state is reset between worker requests (thread/Ractor locality verified) |
| 130 |                      | Notifications (`subscribe`, custom events) | ✅ Done (cache events) | caching_test subscribes to `cache.*` events; custom events unexercised |
| 131 |                      | Time zones (`config.time_zone`, `in_time_zone`) | ✅ Done | kino `/durations_probe` in a worker: `Time.zone.name` is the configured `Europe/Berlin`, an AR timestamp converts via `in_time_zone`, and `Time.use_zone("UTC")` round-trips with the default zone restored. Needs shim `9a44615`: the patched `ActiveSupport::TimeZone.[]` (per-Ractor zone cache — upstream's class-ivar Concurrent::Map is unreadable in workers), a Ractor-aware `TZInfo::DataSource.get` (class variables are forbidden in workers), shareable `TimeZone::MAPPING`, and per-Ractor zoneinfo discovery defaults |
| 132 |                      | Durations / time math (`2.days.ago`, `beginning_of_day`) | ✅ Done | kino `/features/durations_probe` in a worker: duration-range scope (`Post.where(updated_at: 2.days.ago..)` matches fresh rows), `1.day.from_now.end_of_day` / `Time.current.beginning_of_day` math, and `Duration#ago/from_now` yielding `ActiveSupport::TimeWithZone`. Pure Ruby — no shim involvement |
| 133 |                      | Error reporting (`Rails.error` / ErrorReporter) | ✅ Done (qualified) | kino `/error_probe` in a worker: `Rails.error.handle` reports + swallows (the default log subscriber writes through the frozen worker logger) and `Rails.error.record` reports + re-raises with the original class/message. Custom subscribers / context / severity plumbing not exercised |
| 134 |                      | Tagged / broadcast logging          | ✅ Done (qualified) | Main: `config.log_tags = [:request_id]` + `Rails.logger.tagged` round-trips the block value (`features_controller_test`). Worker: `Rails.logger` is a frozen `BroadcastLogger` whose single member is a plain `Logger` — the `TaggedLogging` extend does not survive the shim's logger freeze (known limitation; the probe reports the state and the row documents it). No requests crash: worker-side request paths never call `tagged` |
| 134b|                      | Worker request log lines (subscriber logging) | ✅ Done (shim ≥ this fix) | kino `:ractor` worker, debug level: `Started GET` (always worked, direct `Rails.logger`), plus NOW `Processing by ...` (start_processing), `Post Load (0.5ms) SELECT ...` SQL lines, and `Completed 200 OK in 384ms (Views: 103.9ms \| ActiveRecord: 54.4ms (16 queries, 0 cached) \| GC: 6.1ms)` — all from a worker. Required 4 stacked shim fixes: (1) `_install_base_logger_patch` — the Base.logger readers (class_attribute / `config.logger` delegate / cattr) resolved to the frozen no-op BroadcastLogger or nil in workers; workers now resolve the live per-worker `Rails.logger`; (2) the worker `notifier` was a fresh EMPTY Fanout (zero subscribers — all notification-driven lines dispatched to nobody); it now replays the boot-time subscribers from a frozen snapshot (class delegates via `klass.new`, module delegates like `ActiveRecord::RuntimeRegistry` directly, level gating as worker-local lambdas); (3) unfrozen LogSubscriber constants (`MODES`/`COLORS`/ANSI strings, `INTERNAL_PARAMS`, `IGNORE_PAYLOAD_NAMES`) read worker-side raised IsolationError swallowed into `Could not log ... event` — now registered as shareable constants; (4) `event_reporter` routed through IES (its module-ivar read crashed `StructuredEventSubscriber#silenced?` and the whole instrument call). Tagged logging in workers remains row 134's known limitation |
| 134c|                      | Fragment caching (`cache` helper, SolidCache) | ✅ Done | kino `:ractor` worker, `/posts` twice: fragment caching (outer `cache [...]` fragment + collection-cached `_card` partials) reads/writes SolidCache correctly from a worker (cold renders + writes, warm 23ms outer-fragment hit), `SolidCache::Entry Load/Upsert/Delete All` SQL lines log from the worker, no crashes. The `Read/Write fragment ...` LOG lines also appear worker-side now: required (a) `enable_fragment_cache_logging = true` in production.rb (Rails defaults it false even in main-mode), (b) the shim's `config` fallback fix — the worker `ActionController::Base.config` previously resolved to an EMPTY InheritableOptions (the real value failed shareability on InheritableOptions' self-capturing default_proc + app-graph depth abort; rebuild now flattens the parent chain and cuts shareable subtrees) so the guard read nil, plus (c) the digest path patches the fix exposed: `Digestor.digest` @@digest_mutex → per-Ractor Mutex, `DependencyTracker@trackers` → shareable snapshot constant, TimeZone offset format constants frozen via shareable_constants. Fragment COUNT verified against stock main-mode Rails with a truncated store: cold = identical 12 fragment lines (1 outer read + 5 card reads + 5 card writes + 1 outer write + "Rendered collection [5 times]"), warm = exactly 1 outer read, 7 store entries both — worker counts match stock exactly. The `Completed` line's `(N queries, M cached)` summary also now matches stock: the shim skipped the Executor callback chains in workers (nil `__callbacks`), which took AR's per-request query-cache hook down with it — workers reported `(27 queries, 0 cached)` where stock reports `(27 queries, 6 cached)`; shim `_install_ar_query_cache_patch` re-runs `QueryCache::ExecutorHooks.run/complete` around worker requests and the counts are now stock-identical (see `/query_cache_probe`). The fragment HTML CONTENT is verified too (2026-11-14): with a truncated store, cold/warm/stock/kino pages are byte-identical (6089 bytes, 5 cards each) once the per-request CSRF meta token is normalized — the layout's csrf-token line is the ONLY raw diff, and the cached outer fragment round-trips the full card markup (escaping included) faithfully; touching a post (title + updated_at) busts correctly — the outer key changes, only that post's card key misses and re-writes, the served page shows the edited title immediately, and the following warm request serves the edited title from the re-cached fragment (no stale HTML) |
| 135 | **Security**         | Encrypted credentials               | ✅ Done (implicit) | read at boot in the main Ractor (Devise secret); never read in workers |
| 136 |                      | force_ssl / HSTS / security headers | ✅ Done (qualified) | Default security headers verified on main and worker responses: `X-Frame-Options: SAMEORIGIN`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin` (`features_controller_test` + kino header assertions). `force_ssl`/HSTS not exercised — the kino is plain HTTP with TLS terminating outside; the config stays commented in production.rb |
| 137 |                      | Permissions-Policy                  | ✅ Done (qualified) | A policy is configured (`config.permissions_policy { camera/microphone/geolocation :none }` — the header is NOT emitted without it) and verified main + worker. Rails 8.1 quirk: the middleware class is `PermissionsPolicy` but the emitted header keeps the legacy **`Feature-Policy`** name (`camera 'none'; microphone 'none'; geolocation 'none'`) |
| 138 | **Configuration**    | `config.x` / `config_for` / per-env config | ✅ Done | `config.x.audit.flag` + `config/audit.yml` (shared + per-env) read via `config_for(:audit)`. kino `/features/config_probe` in a worker: both readable worker-side. Required shim `66d3338`: `Railtie::Configuration`'s method_missing option store lives in the `@@options` class variable (forbidden cross-Ractor) — workers now read a frozen freeze-time snapshot (`RRS_FROZEN_OPTIONS` constant) with a per-Ractor IES overlay for writes |
| 139 |                      | Initializers + `to_prepare` hooks   | ✅ Done | Devise, filter_parameters, CSP initializers run at boot |
| 140 | **Testing**          | Parallel testing                    | ✅ Done | `PARALLEL_WORKERS=2 bin/rails test test/models test/controllers` → 129 runs, 0 failures (process forks, not Ractors; the pg fork segfault was already resolved by `gssencmode: disable`) |
| 141 | **CLI**              | `rails runner` / `dbconsole` / `destroy` / `notes` | ✅ Done | `bin/rails runner` (prints), `echo "SELECT 1;" | bin/rails dbconsole` (psql round-trip), `bin/rails destroy migration` on a non-existent name (no-op, no crash), `bin/rails notes` — all smoke-passed |
| 142 |                      | Scaffold-level generators (scaffold / resource / mailer) | ✅ Done | `bin/rails generate scaffold Widget name:string --pretend` plans the full scaffold (migration, model, fixtures, route, controller, views) without touching disk; helper generator covered earlier via API |
| 143 | **Assets**           | `assets:precompile`                 | ✅ Done | `RAILS_ENV=production bin/rails assets:precompile` succeeds (tailwind v4.3.2 writes the bundled CSS) |
| 144 | **Engines**          | Mount an isolated engine            | ✅ Done | `engines/audit_engine` (path gem, `isolate_namespace`, own routes/controller/view) mounted at /audit_engine; kino `GET /audit_engine` in a worker renders the engine-owned view. Required the shim precompute step warming every mounted engine env_config/app (frozen Rails::Engine#env_config + #app lazy memos) |

## Summary

| Status | Count | Features |
|--------|-------|----------|
| ✅ Done | 143 | Rows 1–60 except #50 (already verified), #90 (around_action), plus the guides-sweep evidence and the kino-verified worker rows: 62 (batch processing in workers), 63+64 (aggregates + group/having/distinct in workers), 65 (enum in workers: real-def predicates/bangs/scopes/values reader + replayed EnumType registration), 66–72 (polymorphic, STI, HABTM, nested attributes, counter cache, optimistic + pessimistic locking), 73 (dirty tracking in workers), 74 (normalizes in workers; shim's serialize-cast-value check is DelegateClass-safe in workers), 75 (signed_id round-trip in workers; shim 0.4.2 codec pre-warm), 76 (insert_all/upsert_all in workers), 77 (load_async in workers via per-Ractor executors), 78 (default_scope/unscoped in workers), 79 (strict_loading violation + includes readability in workers), 80 (composite primary keys: tuple find + PK-routed update + RecordNotUnique in workers), 82 (Postgres types: jsonb + string array on AuditLog, worker-side containment + ANY(); ranges/uuid PK not exercised), 83 (advanced migrations: reversible + FK + check constraint, rollback/re-migrate; worker-side FK/jsonb/check exercise), 89 (head), 91 (conditional GET), 92 (basic auth), 93 (cookie jars), 94 (/up), 96 (collection partials), 97 (custom form builder + fields_for/nested-attribute names in workers), 98 (fields_with_errors wrapper), 99 (date/collection select), 100 (text helpers in workers; highlight via the plain-gsub path, sanitize: false), 101 (multipart upload), 107+108 (ActiveJob retry/discard declarations readable from workers + set(queue:, wait:) enqueue from workers via per-Ractor Concurrent executors), 113+116 (boot-registered interceptor + mailer after_action both run during worker-side delivery via the shim's hook-registry snapshot), 129 (CurrentAttributes), 120 (Action Text write + read-back in workers — sanitize still ⛔), 1 (validations now worker-verified via the shim's validator-descriptor replay), 115 (production SMTP shape + mail message build in workers), 132 (duration scopes + time math in workers), 138 (config.x + config_for(:audit) in workers — shim 66d3338), 90 (around_action wrap replay in workers — shim SymbolicTransport#around), 125 (public disk service in workers), 126 (analyzer chain in workers), 127 (blob download + real proxy route streaming in workers — shim a9059bc), 131 (app time zone + use_zone in workers — shim 9a44615), 95 (Live SSE streams from workers), 102 (dom_id in workers), 103 (localized .en views in workers), 104 (turbo-frame server markup in workers), 109 (custom GeoPoint job serializer in workers — shim ActiveJob::Serializers class-ivar freezer), 140 (parallel testing, 2 forked workers), 141 (CLI: runner/dbconsole/destroy/notes), 142 (scaffold --pretend), 143 (assets:precompile), 110 (Solid Queue: worker enqueue + bin/jobs dispatcher performs), 128 (custom AES-256-GCM encrypted disk service in workers), 144 (isolated engine mount in workers), 105 (turbo-rails: stream responses + templates + model-broadcast enqueue in workers; dispatcher performs), 121 (rich_text_area + the full direct-upload endpoint cycle in workers; embed parsing ⛔ Nokogiri), 81 (connects_to/connected_to across two real databases in workers) |
| — of which qualified ✅ | (17 of the 143) | Partially-scoped rows: 1 (worker-verified; unresolvable-proc-condition callbacks skipped in workers), 40, 48, 67 (STI; delegated types pending), 68 (HABTM; has_one :through pending), 82 (ranges/uuid PK not exercised), 87, 92 (basic; digest/token pending), 100 (highlight's default-sanitize path is main-mode only — sanitize is ⛔ in workers), 120 (sanitize ⛔ in workers), 130, 135, 134 (worker-side tagged logging frozen out — TaggedLogging extend does not survive the logger freeze), 136 (force_ssl/HSTS config-level; headers verified), 137 (policy verified; Rails 8.1 emits the legacy Feature-Policy header name), 125 (mirror service not exercised), 126 (image/video/audio analyzers need native libs), 127 (redirect mode not exercised), 133 (custom subscribers/context not exercised) |
| 🔲 To audit | 0 | No pending rows. The only non-✅ row is #50 (Nokogiri — unsupported in workers by design) |
| ⛔ Known limitations | 1 | #50 sanitize / simple_format (Nokogiri, permanent) — #90 `around_action` moved to ✅ by the shim's wrap-style `:around` replay (symbolic filters only) |
| ❌ Broken (worker) | 0 | none — the last ❌ (#98 `fields_with_errors`) was fixed by the validate-chain pass: worker-side `valid?` replays captured validator descriptors, invalid records no longer save in workers |

Tally: 143 ✅ (17 of them qualified) + 1 ⛔ = 144. Counts are maintained with each row flip — last updated 2026-10-22 (Action Text rows 120/121 worker probes) (job resilience 107 + enqueue options 108, mail hooks 113 + mailer callbacks 116, Solid Cache store in workers #27, optimistic 71 + pessimistic 72 locking, normalizes 74, load_async 77, default_scope 78, strict_loading 79, advanced migrations 83, Postgres types 82, custom form builders/fields_for 97, text helpers 100, composite primary keys 80, SMTP shape 115, durations 132, tagged/broadcast logging 134, security headers 136, permissions policy 137, config.x/config_for 138, storage services 125, analyzers 126, blob download/proxy 127, time zones 131, error reporting 133).

## Test Results (as of 2026-10-13)

```
180 runs, 787 assertions, 0 failures, 0 errors, 0 skips
```

- **0 failures, 0 errors, 0 skips** — all feature-level tests pass, including the `:ractor` integration suite (no routes 555)
- **Segfault fixed** — `gssencmode: disable` in database.yml prevents PG fork crash

## Known Ractor Limitations (555 responses in :ractor mode)

As of the last full run (`bin/rails test` → 154 runs, 538 assertions, 0 failures, 0 errors, **0 skips**), no audited route returns 555 or 500 — every audited feature serves from worker Ractors in `:ractor` mode, including the caching stack (fragment / russian-doll / low-level), the number-helper views, and ActiveJob enqueue from a worker (TODO #5 probe → 200 {enqueued: true}).

The one residual worker-Ractor limitation is **HTML sanitization**: the `sanitize` / `simple_format` helpers are backed by Nokogiri, whose document parser is a **ractor-unsafe C method** (Ruby only permits it in the main Ractor). This is unfixable in the shim — full write-up in the shim's `COMPATIBILITY.md` (`actionview — sanitize / simple_format`). This app sidesteps it: user content is rendered escaped via ERB (XSS-safe) with `whitespace-pre-wrap`, so no Nokogiri call runs in workers.

Caveat on the caching claims (RESOLVED 2026-10-13, TODO #27): the `:ractor`
kino runs `perform_caching = true` with the **real production store** —
`:solid_cache_store` (DB-backed via `config/cache.yml`). `GET /posts`
exercises fragment + low-level caching through Solid Cache, and the kino's
`GET /solid_cache_probe` proves the worker round-trip end-to-end:
`Rails.cache.fetch` miss+hit inside a worker Ractor persists a
`solid_cache_entries` row (entries_delta ≥ 1) and the hit returns the cached
value. Worker-side Solid Cache required the shim's connects_to pool fallback
(SolidCache::Record carries its own `default_shard` from cache.yml) and the
per-Ractor `Entry.select_sql` memo patch.

**What WORKS in :ractor mode:**
- `GET /posts/new` (unauth) → 302 redirect (Devise before_action replay)
- `POST /posts` (bad CSRF) → 422 (CSRF validation in worker)
- `DELETE /users/sign_out` → 422 (CSRF validation)
- All in-process test suite tests (154/154 pass)

## Shim fixes required by the newly-audited features (2026-10-05)

Exercising low-level caching + number helpers in worker Ractors surfaced three
isolation walls in the shim; all fixed in the local shim repo (the test app's
Gemfile points at `path: "../ractor-rails-shim"` during development):

1. `ActiveSupport::Cache::OPTION_ALIASES` — Rails freezes the Hash
   shallowly, its Array values stay unfrozen → every `Store#fetch`/`read`/
   `write` from a worker died with IsolationError. Registered in
   `SHAREABLE_CONSTANTS` (deep-frozen at boot).
2. `ActiveSupport::Cache::Coder` pack templates + deserializer registries —
   read during cache-entry deserialization (`Coder#load`); unfrozen Strings/
   Hashes. Registered the same way.
3. `Cache::SerializerWithFallback::MessagePackWithFallback#available?` —
   lazily memoizes a class ivar; a worker making the first probe crashed on
   the ivar WRITE. Fixed by warming the probes in main before the freeze
   (`_warm_cache_serializer_fallbacks!`, wired into the
   `AppShareabilizer` pipeline).
4. `ActiveSupport::NumberHelper::NumberConverter::DEFAULTS` (+ the delimited/
   human/human-size constants) — read on every number-helper call;
   registered in `SHAREABLE_CONSTANTS`.

Shim regression specs: `ractor-rails-shim/spec/cache_option_aliases_shareable_spec.rb`
(current shim suite: 835 runs, 0 failures).

## Living without Nokogiri (#50 workaround)

**Yes, it is possible to run this app without ever calling Nokogiri — and
that is the recommended posture.** The gem cannot be removed from the
bundle (it is a hard transitive dependency of Rails itself:
`actionview` → `rails-html-sanitizer` → `Loofah` → `Nokogiri`, plus
`rails-dom-testing` for DOM test assertions), but it can stay **uncalled**:
an un-triggered C extension is harmless in worker Ractors.

### What the app does instead

A typical Rails view renders user content with `sanitize` (strips dangerous
tags, allows some HTML) or `simple_format` (wraps text in `<p>` tags). Both
go through `rails-html-sanitizer` → Loofah → Nokogiri. `posts/show` replaces
them with one line:

```erb
<div class="whitespace-pre-wrap text-gray-700"><%= @post.body %></div>
```

- **XSS safety** comes from ERB: `<%= %>` HTML-escapes everything, so
  `<script>alert(1)</script>` renders as inert text (`&lt;script&gt;...`).
  This is *stricter* than `sanitize`, which whitelists some HTML through —
  no HTML survives at all here.
- **Formatting** comes from the Tailwind `whitespace-pre-wrap` class: the
  browser renders `
` in the body as line breaks, which is what
  `simple_format` was doing.

Trade-off: users get no rich text (no `<b>`, no links) — everything renders
as literal text.

### Advice for this app (and any `:ractor`-mode Rails app)

1. **Never call Nokogiri-backed helpers from worker-rendered code.** The
   offenders, all Nokogiri/Loofah-backed: `sanitize`, `sanitize_css`,
   `strip_tags`, `strip_links`, and `simple_format` (it sanitizes by
   default — `simple_format(text, sanitize: false)` skips it, but then
   never pass user content through it unescaped).
2. **Never call `Nokogiri` / `Loofah` directly in worker-reachable paths**
   (parsing HTML/XML fragments, building documents). The guard is a C
   method that only the main Ractor may call — the shim's `_install_loofah_patch`
   makes Loofah's `document_klass` per-Ractor, but it cannot lift the
   C-extension restriction (no shim patch can).
3. **Prefer ERB escaping + CSS.** `<%= %>`, `whitespace-pre-wrap`, and
   friends cover the "untrusted user text" case completely and are free.
4. **For rich text, use a pure-Ruby formatter** — e.g. `kramdown` (pure
   Ruby Markdown) — and render its *output* unescaped (`<%= raw %>`) only
   if you trust the formatter's output model; kramdown escapes raw HTML in
   the input by default. Avoid `commonmarker`/`nokogiri`-based converters
   (C exts).
5. **If you truly need Nokogiri**, the options are: do it in the main
   Ractor only (`Ractor.main?` guard), or sanitize in a separate process
   (background job in thread mode / a service), or wait for upstream
   Nokogiri Ractor-safety. See the shim's `COMPATIBILITY.md` row for the
   full analysis.

Legend: ✅ Already verified | 🔲 Pending | ⛔ Unsupported (worker-Ractor incompatible by design — e.g. ractor-unsafe C ext; must be avoided/worked around in app code, not a shim bug to fix) | ❌ Known broken | ⚠️ Suspected limitation — verify before relying on it
