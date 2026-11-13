require "active_support/core_ext/integer/time"

Rails.application.configure do
  # RAILS_FEATURES.md #121/#127: the default Active Storage service for the
  # :ractor boot's production semantics. Without it `ActiveStorage::Blob.service`
  # is nil, so the direct-upload endpoint and the disk service URL cannot
  # resolve a default service in workers.
  config.active_storage.service = :test_public

  # Prepare the ingress controller used to receive mail
  # config.action_mailbox.ingress = :relay

  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Rails 8.1 enables YJIT in production by default (config.yjit = !local?).
  # Under kino :ractor on stock Ruby 4.0.6, YJIT's per-request method-table
  # barriers and call-cache invalidation stall all worker Ractors, so the
  # YJIT-off path is dramatically faster (yaroslav's issue #6 measurement:
  # /up at -w5 went 2,800 -> 13,269 rps). The bench harness sets
  # BENCH_YJIT_OFF=1 to disable YJIT for a scenario; when unset YJIT stays
  # on (the Rails default), so both can be A/B compared from one codebase.
  config.yjit = false if ENV["BENCH_YJIT_OFF"]

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # When KINO_DEBUG is set, let exceptions propagate out of the Rails
  # middleware stack (instead of being rescued into a 500) so the kino
  # debug wrapper can capture the real backtrace. Test-harness only.
  if ENV["KINO_DEBUG"]
    config.action_dispatch.show_exceptions = :none
  end

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  # config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  # config.force_ssl = true

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  # RAILS_FEATURES.md #137: Permissions-Policy — the header is NOT set
  # unless the policy is configured; declare the kino-app's policy here so
  # responses carry it (asserted in features_controller_test and from
  # workers via the kino).
  config.permissions_policy do |policy|
    policy.camera :none
    policy.microphone :none
    policy.geolocation :none
  end

  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  config.cache_store = :solid_cache_store

  # Rails defaults this to false (abstract_controller/caching.rb) — without it
  # ActionController::LogSubscriber#write_fragment/read_fragment return early
  # and "Write/Read fragment ..." lines never appear (in main-mode Rails too).
  # Enabled so the kino exercises the fragment-log path in workers as well.
  config.action_controller.enable_fragment_cache_logging = true

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

# Enable DNS rebinding protection and other `Host` header attacks.
# config.hosts = [
#   "example.com",     # Allow requests from example.com
#   /.*\.example\.com/ # Allow requests from subdomains like `www.example.com`
# ]
#
# Skip DNS rebinding protection for the default health check endpoint.
# config.host_authorization = { exclude: ->(request) { request.path == "/up" } }

# --- RAILS_FEATURES.md #110: Solid Queue adapter (production semantics) ---
# The :ractor kino boots with RAILS_ENV=production, so this applies to the
# frozen graph: `perform_later` from worker Ractors is a DB write into the
# solid_queue_* tables. Job EXECUTION runs in the separate dispatcher
# process (`bin/jobs`), which boots the same app threaded in the MAIN
# Ractor — jobs never perform inside worker Ractors.
config.active_job.queue_adapter = :solid_queue

  # --- Mail delivery (manual testing in `kino -m ractor` mode) ---  # Point ActionMailer at MailCatcher so welcome emails are captured and
  # inspectable at http://127.0.0.1:1080 instead of hitting a real SMTP server.
  # NOTE: delivery from a *worker Ractor* is currently a known limitation
  # (ActionMailer::Base#config resolves to nil in the worker, so mailer
  # rendering raises before delivery) — see FEATURES.md TODO #3. This config
  # applies to the main-Ractor / non-worker paths and the job adapter below.
  config.action_mailer.delivery_method = :smtp
  config.action_mailer.smtp_settings = { address: "127.0.0.1", port: 1025 }
  config.action_mailer.raise_delivery_errors = true
end
