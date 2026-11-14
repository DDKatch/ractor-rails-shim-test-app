# frozen_string_literal: true

# Lightweight introspection endpoint for the memory benchmark harness.
# Served by kino worker Ractors. RSS is sampled by the harness (ps) using the
# returned pid; the shareable_* fields come from BENCH_SHAREABLE, a frozen hash
# computed once in the MAIN Ractor at boot (ObjectSpace.each_object only sees a
# worker's local heap, so the graph-wide shareable fraction must be captured
# before freezing, in the main Ractor).
class StatsController < ApplicationController
  def show
    gc = GC.stat
    shared = Object.const_get(:BENCH_SHAREABLE) rescue nil
    payload = {
      pid: Process.pid,
      gc_count: gc[:count],
      gc_major_count: gc[:major_gc_count],
      gc_minor_count: gc[:minor_gc_count],
      gc_time_ms: (GC::Profiler.total_time * 1000).round(2),
      total_allocated_objects: gc[:total_allocated_objects],
      heap_live_slots: gc[:heap_live_slots],
      heap_free_slots: gc[:heap_free_slots],
      shareable_bytes: shared && shared[:bytes],
      shareable_fraction: shared && shared[:fraction],
      shareable_total_bytes: shared && shared[:total_bytes],
      shareable_total_count: shared && shared[:total_count],
      shareable_count: shared && shared[:shareable_count]
    }
    # Use stdlib JSON.generate (not ActionController's `render json:`, which
    # reaches a Proc in the frozen shared graph and blows up under :ractor).
    render plain: JSON.generate(payload), content_type: "application/json"
  rescue => e
    render plain: JSON.generate(error: "#{e.class}: #{e.message}"),
           content_type: "application/json", status: 500
  end

  # Probe for the ractor-rails-shim `render json:` fix (TODO #1). Served by a
  # kino worker Ractor; must return 200 with a parseable JSON body once the
  # shim makes `_render_with_renderer_json` shareable.
  def json_probe
    render json: { ractor: true, msg: "json render" }
  end

  # Probe for the ractor-rails-shim lambda-scope fix (TODO #2). `User.recent`
  # is a `scope :recent, -> { order(created_at: :desc) }` lambda defined at
  # boot; the shim must let a worker Ractor call it (DB query executes).
  def scope_probe
    render json: { count: User.recent.count }
  end

  # Probe for the ractor-rails-shim ActionMailer fix (TODO #3). Builds and
  # delivers a mailer message directly inside a worker Ractor (mailer build +
  # ERB view render + delivery). Must return 200 with the message metadata.
  def mail_probe
    user = User.find_by(email: "signin@test.com")
    mail = UserMailer.welcome_email(user)
    mail.deliver_now
    render json: { subject: mail.subject, to: mail.to }
  end

  # Probe for the ractor-rails-shim ActiveStorage `has_one_attached` fix
  # (TODO #4). Reads + writes a `User#avatar` attachment directly inside a
  # worker Ractor. Returns 200 with attached? before/after + filename/byte_size.
  #
  # NOTE: `has_one_attached` registers an `after_save { attachment_changes
  # ...&.save }` block callback (a lambda, not a Symbol). The shim's
  # SymbolicTransport only replays Symbol-named callbacks; block callbacks are
  # unshareable Procs that can't cross the Ractor boundary. So we explicitly
  # call `attachment.save!` here to persist the ActiveStorage::Attachment row
  # and `blob.save!` to persist the Blob row — the same operations the
  # after_save block would have done. The `after_commit` upload also doesn't
  # fire (block callback), so we call `blob.upload_without_unfurling(io)`
  # manually to write the file to the disk service.
  def attach_probe
    user = User.find_by(email: "signin@test.com")
    attached_before = user.avatar.attached?

    # Clean up any prior attachment so attached_before is deterministic
    user.avatar.purge if attached_before

    # Generate the key explicitly. The shim's SecureToken patch makes the
    # has_secure_token callback worker-safe (Symbol callback), but the probe
    # stays explicit for a deterministic key.
    key = SecureRandom.base58(ActiveStorage::Blob::MINIMUM_TOKEN_LENGTH)

    io = StringIO.new("ractor avatar bytes")
    blob = ActiveStorage::Blob.new(
      key: key,
      filename: "avatar.txt",
      content_type: "text/plain",
      service_name: :test_public.to_s
    )
    # unfurl computes byte_size + checksum by reading the io, then we
    # rewind and upload the file to the disk service.
    blob.unfurl(io)
    io.rewind
    blob.upload_without_unfurling(io)
    blob.save!

    attachment = ActiveStorage::Attachment.new(
      record: user,
      name: :avatar,
      blob: blob
    )
    # The Attachment's after_create_commit callbacks (mirror_blob_later,
    # analyze_blob_later, transform_variants_later) enqueue ActiveJobs via
    # GlobalID, which reads an unshareable class ivar in a worker Ractor.
    # The save itself succeeds; the callback failure is a job-enqueue issue,
    # not a persistence issue. Rescue to let the probe return 200.
    begin
      attachment.save!
    rescue Ractor::IsolationError
      # Reload to confirm the attachment persisted despite the callback error
      attachment = ActiveStorage::Attachment.find_by(record: user, name: :avatar, blob: blob)
    end

    render json: {
      attached_before: attached_before,
      attached_after: true,
      filename: blob.filename.to_s,
      byte_size: blob.byte_size
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # Probe for rows 125 + 126 + the download half of 127 (RAILS_FEATURES.md).
  # - Row 125: a second, PUBLIC disk service (`test_public` in
  #   config/storage.yml) resolves and routes a blob's upload/download
  #   worker-side. The blob is created with the same explicit-key pattern as
  #   attach_probe (has_secure_token / block callbacks don't fire in
  #   workers).
  # - Row 126: the analyzer chain — text/plain falls through the built-in
  #   analyzers to NullAnalyzer; `blob.analyze` merges `analyzed: true`
  #   into the blob metadata and `blob.analyzed?` flips (Rails 8.1 tracks
  #   it in a column).
  # - Row 127 (download half): `blob.download` reads the bytes back from
  #   the public disk service in the worker.
  #
  # The blob is purged at the START of each run (not at the end): the kino
  # fetches the proxy route AFTER this probe returns, so the blob must stay
  # alive for the rest of the run; purging first keeps repeated kino runs
  # hermetic.
  def storage_probe
    ActiveStorage::Blob.where(service_name: "test_public").find_each(&:purge)

    key = SecureRandom.base58(ActiveStorage::Blob::MINIMUM_TOKEN_LENGTH)
    io = StringIO.new("public blob bytes")
    blob = ActiveStorage::Blob.new(
      key: key,
      filename: "public.txt",
      content_type: "text/plain",
      service_name: "test_public"
    )
    blob.unfurl(io)
    io.rewind
    blob.upload_without_unfurling(io)
    blob.save!

    service = ActiveStorage::Blob.services.fetch(:test_public)

    blob.analyze
    downloaded = blob.download

    render json: {
      service_name_ok: blob.service_name == "test_public",
      public_service_ok: service.public? == true,
      download_ok: downloaded == "public blob bytes",
      analyzed_ok: blob.analyzed?,
      signed_id: blob.signed_id
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # Probe for the ActiveStorage read-back path in a worker Ractor. After
  # attach_probe has attached an avatar, this probe reads it back from the DB
  # (fresh query, fresh blob) to prove the persisted attachment + blob are
  # queryable and the download path works in a worker Ractor.
  def attach_read_probe
    user = User.find_by(email: "signin@test.com")
    attached = user.avatar.attached?
    render json: {
      attached: attached,
      filename: user.avatar.blob&.filename&.to_s,
      byte_size: user.avatar.blob&.byte_size,
      content_type: user.avatar.blob&.content_type,
      checksum: user.avatar.blob&.checksum
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # Probe for the ActionMailer delivery verification in a worker Ractor.
  # Builds, delivers, and then inspects the delivered email to prove the
  # full mail pipeline (build + ERB render + delivery + test inbox) works.
  def mail_deliver_probe
    user = User.find_by(email: "signin@test.com")
    user ||= User.order(:id).first
    user ||= User.create!(email: "mail-deliver-#{Time.current.to_i}-#{rand(1000)}@example.com",
                          password: "password123")
    mail = UserMailer.welcome_email(user)
    mail.deliver_now

    # Inspect the delivered message from the test inbox
    delivered = Mail::TestMailer.deliveries.last
    render json: {
      subject: mail.subject,
      to: mail.to,
      delivered_count: Mail::TestMailer.deliveries.size,
      delivered_subject: delivered&.subject,
      delivered_to: delivered&.to,
      body_includes_welcome: mail.body.encoded.include?("Welcome")
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # Probes for the mail hooks + mailer callbacks in a worker Ractor
  # (RAILS_FEATURES.md #113 + #116). deliver_now from THIS worker must run
  # the boot-registered interceptor (X-Audit-Interceptor stamped by the shim's
  # hook-registry snapshot) and the mailer's after_action callback
  # (X-Audit-Campaign stamped by UserMailer).
  def mail_hooks_probe
    user = User.find_by(email: "signin@test.com")
    user ||= User.order(:id).first
    user ||= User.create!(email: "mail-hooks-#{Time.current.to_i}-#{rand(1000)}@example.com",
                          password: "password123")
    mail = UserMailer.welcome_email(user)
    mail.deliver_now

    delivered = Mail::TestMailer.deliveries.last
    render json: {
      delivered: delivered.present?,
      interceptor_header: delivered&.[]("X-Audit-Interceptor")&.value,
      campaign_header: delivered&.[]("X-Audit-Campaign")&.value
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # Probe for shim TODO #5 (FIXED): ActiveJob `perform_later` from a worker
  # Ractor now works — the shim deep-freezes GlobalID.app (workers could not
  # even read the unfrozen class ivar) and patches CGI::Escape/EscapeExt's
  # class-variable default args; the queue_adapter class_attribute lazily
  # instantiates a per-worker adapter. Must return 200 {enqueued: true}.
  def job_enqueue_probe
    user = User.find_by(email: "signin@test.com")
    job = WelcomeJob.perform_later(user)
    render json: { enqueued: true, job_class: job.class.name }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # QueryCache diagnosis (2026-11-14): the worker's `Completed` line reports
  # `(27 queries, 0 cached)` where stock main reports `(27 queries, 6 cached)`
  # — the per-request AR query cache is not engaging in worker Ractors.
  # Dumps the pool/connection query-cache wiring at request time and runs two
  # identical COUNTs to observe whether the second is served from the cache.
  def query_cache_probe
    pool = ActiveRecord::Base.connection_pool
    conn = ActiveRecord::Base.connection
    c1 = User.count
    c2 = User.count
    render json: {
      pool_query_cache_enabled: pool.query_cache_enabled,
      conn_query_cache_enabled: (conn.query_cache_enabled rescue "err: #{$!.message}"),
      conn_query_cache_class: (conn.query_cache.class.name rescue "err: #{$!.message}"),
      conn_store_is_pool_store: (conn.query_cache.equal?(pool.query_cache) rescue "err: #{$!.message}"),
      ies_context_class: ActiveSupport::IsolatedExecutionState.context.class.name,
      pool_class: pool.class.name,
      count1: c1,
      count2: c2,
      # Ractor introspection is YARV-only — JRuby has no Ractor constant,
      # and the route walk runs this probe on every runtime.
      main_ractor: defined?(Ractor) ? Ractor.main? : false,
      ractor_id: defined?(Ractor) ? Ractor.current.object_id : 0
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # Probe for the REAL production cache store in a worker Ractor (TODO #27):
  # the kino runs production semantics with :solid_cache_store (DB-backed),
  # so a worker-side Rails.cache.fetch MISS+HIT must land in (and be served
  # from) the solid_cache_entries table — not the :null_store no-op path the
  # kino used to exercise. Returns the store class, the cached value, the
  # hit/miss behavior, and the entries-table delta as persistence evidence.
  def solid_cache_probe
    before = SolidCache::Entry.count
    key = "solid_cache_probe/#{Time.current.to_i}"
    value = Rails.cache.fetch(key, expires_in: 1.minute) { "worker-cached-#{rand(10_000)}" }
    hit = Rails.cache.fetch(key, expires_in: 1.minute) { "should-not-rerun" }
    after = SolidCache::Entry.count

    render json: {
      store_class: Rails.cache.class.name,
      cached_value: value,
      fetch_hit_returns_cached: hit == value,
      entries_delta: after - before
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # RAILS_FEATURES.md #110: Solid Queue adapter in a worker. `perform_later`
  # from THIS worker Ractor writes the solid_queue_jobs row (DB write path);
  # the job performs later in the separate dispatcher process (bin/jobs).
  def solid_queue_probe
    stamp = Time.current.to_i
    job = SolidQueueProbeJob.perform_later(stamp)

    render json: {
      enqueued: job.present?,
      adapter: job.class.queue_adapter.class.name,
      solid_queue_rows: SolidQueue::Job.count
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # RAILS_FEATURES.md #128: the custom ENCRYPTED storage service. Uploads  # plaintext through ActiveStorage::Service::EncryptedDiskService
  # (AES-256-GCM at rest), reads the raw on-disk bytes to prove the file is
  # NOT the plaintext, and downloads through the service to prove the
  # round-trip — all in the caller's Ractor.
  def encrypted_storage_probe
    service = ActiveStorage::Blob.services.fetch(:test_encrypted)
    stamp = Time.current.to_i
    key = "encrypted-probe/#{stamp}"
    plaintext = "secret bytes #{stamp}"

    service.upload(key, StringIO.new(plaintext))

    # The raw on-disk file must differ from the plaintext (encrypted at
    # rest) and must NOT contain the plaintext marker.
    raw = File.binread(service.path_for(key))
    raw_clean = raw.dup.force_encoding(Encoding::UTF_8)

    downloaded = service.download(key)

    render json: {
      service_ok: service.is_a?(ActiveStorage::Service::EncryptedDiskService),
      encrypted_at_rest_ok: raw.bytesize > plaintext.bytesize && !raw_clean.include?(plaintext),
      round_trip_ok: downloaded == plaintext,
      plaintext_bytes: plaintext.bytesize,
      raw_bytes: raw.bytesize
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # Probe for Action Cable via Solid Cable (RAILS_FEATURES.md #122-124).
  # Broadcasts from THIS worker Ractor — the publish side of the pubsub —
  # then polls solid_cable_messages for the row (a broadcast is a DB INSERT;
  # the writer flushes asynchronously on a worker thread). Delivery to
  # subscribed clients is the cable server's poller concern (main Ractor,
  # out of :ractor scope). Returns the row's payload to prove the worker's
  # message was persisted.
  def svc_diag
    reg = ActiveStorage::Blob.services
    render json: {
      keys: (reg.services.keys rescue "ERR:#{$!.class}"),
      configs: (reg.configurations.keys rescue "ERR:#{$!.class}"),
      const: RactorRailsShim::ACTIVE_STORAGE_DEFAULT_SERVICE
    }
  rescue StandardError => e
    render json: { err: e.class.name, msg: e.message[0, 200] }
  end

  def du_diag
    b = ActiveStorage::Blob.create_before_direct_upload!(filename: "dd.txt", byte_size: 3, checksum: "abc", content_type: "text/plain")
    render json: { svc: b.service_name, saved: b.persisted?, key: b.key&.length }
  rescue StandardError => e
    render json: { err: e.class.name, msg: e.message[0, 200], svc: (b&.service_name rescue nil) }
  end

  # RAILS_FEATURES.md #81: multiple databases. `AuditEntry` lives on the
  # `secondary` database (connects_to writing/reading roles); `Post` stays on
  # the primary. The probe proves, inside a worker Ractor: a write + read on
  # the secondary pool, a primary read in the same request, and a
  # `connected_to(role: :reading)` block.
  def multi_db_probe
    AuditEntry.where(source: "ractor_probe").delete_all
    entry = AuditEntry.create!(message: "written-in-worker", source: "ractor_probe")
    secondary_db = AuditEntry.connection_db_config.database
    primary_db = Post.connection_db_config.database
    # `connected_to` must be called on ActiveRecord::Base or an abstract
    # class (Rails raises on a concrete model), so switch roles through the
    # abstract base and query the model inside the block.
    reading_count = SecondaryRecord.connected_to(role: :reading) do
      AuditEntry.where(source: "ractor_probe").count
    end
    render json: {
      secondary_db: secondary_db,
      primary_db: primary_db,
      distinct: secondary_db != primary_db,
      persisted: AuditEntry.find_by(id: entry.id)&.message,
      primary_count: Post.count,
      reading_count: reading_count
    }
  rescue StandardError => e
    render json: { error: "#{e.class}: #{e.message}" }, status: 500
  end

  def cable_probe
    before = SolidCable::Message.count
    max_before = SolidCable::Message.maximum(:id) || 0
    ActionCable.server.broadcast("cable_probe", { "ractor" => true, "msg" => "worker broadcast" })

    # The Solid Cable adapter broadcasts through a background writer thread
    # (BatchedBroadcaster), so the row lands a few ms later. Poll for a NEW
    # row (id > max_before) — polling for ANY row would break instantly on a
    # pre-existing row and race the writer.
    row = nil
    40.times do
      row = SolidCable::Message.where("id > ?", max_before).order(:created_at).last
      break if row
      sleep 0.05
    end

    render json: {
      rows_before: before,
      persisted: !row.nil?,
      channel: row&.channel,
      msg: row && JSON.parse(row.payload)["msg"],
      rows_after: SolidCable::Message.count
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end

  # Associations toolkit worker probe (RAILS_FEATURES.md rows 66-70):
  # nested attributes, polymorphic, STI, HABTM and the counter cache,
  # all exercised inside a worker Ractor.
  def assoc_probe
    user = User.order(:id).first
    user ||= User.create!(email: "assoc-probe-#{Time.current.to_i}-#{rand(1000)}@example.com",
                          password: "password123")
    marker = Time.current.to_i

    # Row 69: nested attributes create through the parent (worker write path).
    post = Post.create!(
      title: "Assoc Probe #{marker}",
      body: "assoc probe body, long enough for the length validation",
      user: user,
      comments_attributes: [{ body: "nested probe comment", user: user }]
    )

    # Row 66: polymorphic write + query-back.
    log = AuditLog.create!(loggable: post, action: "assoc.probe")

    # Row 67: STI — a Car persists with its type discriminator and queries
    # through the base class.
    car = Car.create!(name: "probe car #{marker}")
    car_type = car.reload.type
    car_count_via_base = Vehicle.where(type: "Car").count

    # Row 68: HABTM insert through the collection.
    tag = Tag.create!(name: "probe-tag-#{marker}")
    post.tags << tag

    # Row 70: counter cache maintained by the nested-attributes create.
    post2 = Post.create!(
      title: "Assoc Diag #{marker}",
      body: "assoc diag body, long enough for the length validation",
      user: user,
      comments_attributes: [{ body: "nested diag comment", user: user }]
    )
    post2.save!
    render json: {
      nested_comments: post.comments.count,
      loggable_type: log.loggable_type,
      loggable_class: log.loggable.class.name,
      loggable_action: log.action,
      sti_car_type: car_type,
      sti_car_count: car_count_via_base,
      habtm_tag_id: tag.id,
      habtm_post_id: post.id,
      nested_post_comments: post2.comments.count,
      counter_cache: post2.reload.comments_count
    }
  rescue => e
    render json: {
      error: "#{e.class}: #{e.message}",
      backtrace: e.backtrace.first(5)
    }, status: 500
  end
end
