require "test_helper"

# RAILS_FEATURES.md #122-124: Action Cable via Solid Cable (the Rails 8
# default database-backed pubsub). A broadcast is a DB INSERT into
# solid_cable_messages — verifiable without a WebSocket client or the
# cable server; delivery to subscribed clients is the cable server's
# poller job (a main-Ractor concern in the kino, out of :ractor scope).
# The worker-side broadcast path is probed by GET /cable_probe in the
# :ractor kino (ractor_server_test.rb).
class SolidCableAuditTest < ActiveSupport::TestCase
  setup do
    SolidCable::Message.delete_all
    # Rails' test machinery (turbo-rails' Broadcastable::TestHelper ->
    # ActionCable::TestHelper, included into every ActiveSupport::TestCase
    # through a load-order-dependent on_load chain) swaps
    # ActionCable.server's pubsub to the buffered Test adapter in
    # before_setup — on some load orders this test's own broadcast is
    # then buffered and never reaches the DB. Reset to the real
    # configured adapter so the audit observes the production
    # broadcast path deterministically on every runtime.
    ActionCable.server.instance_variable_set(:@pubsub, nil)
  end

  test "broadcast lands in solid_cable_messages as a DB row" do
    ActionCable.server.broadcast("solid_cable_audit", { "ractor" => false, "msg" => "main broadcast" })

    # Broadcasts flush asynchronously (writer_batch_delay: 1ms + margin).
    # Poll up to 30s: the pass path breaks on the first row (~0.1s), but the
    # writer thread's FIRST flush occasionally lags — observed ~1s under
    # full-suite parallel load (MRI) and >10s once on a cold process (both
    # runtimes; solid_cable's BatchedBroadcaster flushes from a background
    # thread through Rails.application.executor.wrap, and that first
    # cross-thread executor spin-up is the slow step). A writer that never
    # flushes still fails — at the 30s budget.
    row = nil
    300.times do
      row = SolidCable::Message.order(:created_at).last
      break if row
      sleep 0.1
    end

    if row.nil?
      # The writer thread flushes asynchronously; if the row is absent the
      # SolidCable broadcaster's writer never flushed (see poll comment).
      b = (ActionCable.server.pubsub.send(:broadcaster) rescue nil)
      q = b ? (b.send(:queue).size rescue "?") : "n/a"
      t = Thread.list.select { |th| th.name.to_s.include?("solid_cable") }
           .map { |th| th.name.to_s }.join(",")
      warn "SC-DEBUG row-missing: queue=#{q.inspect} writer_threads=#{t.inspect}"
    end

    assert row, "broadcast must be persisted as a solid_cable_messages row"
    assert_equal "solid_cable_audit", row.channel
    assert_equal "main broadcast", JSON.parse(row.payload)["msg"]
  end
end
