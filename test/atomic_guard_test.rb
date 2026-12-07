require_relative "test_helper"

module AtomicGuardSharedTests
  include AtomicGuard::Minitest

  def test_detects_two_implicit_creates
    err = assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check do
        Order.create!(status: "pending")
        Payment.create!(amount: 100)
      end
    end

    assert_equal 2, err.transactions.size
    assert_match(/orders/, err.message)
    assert_match(/payments/, err.message)
  end

  def test_atomic_alias_works
    assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.atomic do
        Order.create!(status: "a")
        Payment.create!(amount: 100)
      end
    end
  end

  def test_detects_two_explicit_transactions
    assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check do
        ActiveRecord::Base.transaction { Order.create!(status: "a") }
        ActiveRecord::Base.transaction { Payment.create!(amount: 200) }
      end
    end
  end

  def test_detects_bare_update_all_twice
    order = Order.create!(status: "init")

    err = assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check do
        Order.where(id: order.id).update_all(status: "step1")
        Order.where(id: order.id).update_all(status: "step2")
      end
    end

    assert_equal 2, err.transactions.size
    assert_equal(%i[autocommit autocommit], err.transactions.map { |t| t[:kind] })
  end

  def test_detects_mixed_update_all_and_create
    order = Order.create!(status: "init")

    assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check do
        Order.where(id: order.id).update_all(status: "step1")
        Payment.create!(amount: 300)
      end
    end
  end

  def test_allows_single_explicit_transaction_with_multiple_writes
    result = AtomicGuard.check do
      ActiveRecord::Base.transaction do
        Order.create!(status: "paid")
        Payment.create!(amount: 500)
        :ok
      end
    end

    assert_equal :ok, result
  end

  def test_allows_nested_requires_new_savepoint_within_single_transaction
    assert_atomic do
      ActiveRecord::Base.transaction do
        Order.create!(status: "paid")
        ActiveRecord::Base.transaction(requires_new: true) do
          Payment.create!(amount: 500)
        end
      end
    end
  end

  def test_allows_reads_between_or_without_writes
    Order.create!(status: "existing")

    assert_atomic do
      Order.where(status: "existing").to_a
      ActiveRecord::Base.transaction { Order.count }
      Payment.create!(amount: 100)
      Payment.count
    end
  end

  def test_allows_rollback_followed_by_commit
    assert_atomic do
      ActiveRecord::Base.transaction do
        Order.create!(status: "will_rollback")
        raise ActiveRecord::Rollback
      end

      ActiveRecord::Base.transaction do
        Payment.create!(amount: 100)
      end
    end
  end

  def test_allows_outer_empty_with_inner_requires_new_rollback_then_commit
    assert_atomic do
      ActiveRecord::Base.transaction do
        ActiveRecord::Base.transaction(requires_new: true) do
          Order.create!(status: "restarted")
          raise ActiveRecord::Rollback
        end
      end

      Payment.create!(amount: 100)
    end
  end

  def test_allows_outer_write_with_inner_requires_new_rollback
    assert_atomic do
      ActiveRecord::Base.transaction do
        Order.create!(status: "kept")
        ActiveRecord::Base.transaction(requires_new: true) do
          Payment.create!(amount: 999)
          raise ActiveRecord::Rollback
        end
      end
    end
  end

  def test_allows_exception_rollback_followed_by_commit
    assert_atomic do
      begin
        ActiveRecord::Base.transaction do
          Order.create!(status: "failed")
          raise "boom"
        end
      rescue RuntimeError => e
        assert_equal "boom", e.message
      end

      Payment.create!(amount: 100)
    end
  end

  def test_allows_joining_caller_outer_transaction
    ActiveRecord::Base.transaction do
      assert_atomic do
        Order.create!(status: "a")
        Payment.create!(amount: 100)
      end
    end
  end

  def test_default_strict_mode_detects_split_even_with_external_io
    refute_atomic do
      Order.create!(status: "pending")
      AtomicGuard.record_external_io!("stripe_charge")
      Payment.create!(amount: 100)
    end
  end

  def test_default_strict_mode_detects_split_even_with_active_job_notification
    refute_atomic do
      Order.create!(status: "pending")
      ActiveSupport::Notifications.instrument("enqueue.active_job") { :enqueued }
      Payment.create!(amount: 100)
    end
  end

  def test_allows_saga_split_when_allow_after_external_io_is_enabled
    assert_atomic(allow_after_external_io: true) do
      Order.create!(status: "pending")
      AtomicGuard.record_external_io!("stripe_charge")
      Payment.create!(amount: 100)
    end
  end

  def test_allows_saga_split_separated_by_active_job_notification_when_enabled
    assert_atomic(allow_after_external_io: true) do
      Order.create!(status: "pending")
      ActiveSupport::Notifications.instrument("enqueue.active_job") { :enqueued }
      Payment.create!(amount: 100)
    end
  end

  def test_still_detects_multiple_txns_after_external_io
    refute_atomic(allow_after_external_io: true) do
      Order.create!(status: "pending")
      AtomicGuard.record_external_io!("stripe_charge")
      Payment.create!(amount: 100)
      Order.create!(status: "done")
    end
  end

  def test_does_not_reset_when_external_io_happens_inside_second_transaction
    refute_atomic(allow_after_external_io: true) do
      Order.create!(status: "pending")
      ActiveRecord::Base.transaction do
        Payment.create!(amount: 100)
        AtomicGuard.record_external_io!("io_inside_txn")
      end
    end
  end

  def test_does_not_reset_when_external_io_happens_before_write_inside_second_transaction
    refute_atomic(allow_after_external_io: true) do
      Order.create!(status: "pending")
      ActiveRecord::Base.transaction do
        AtomicGuard.record_external_io!("io_before_write")
        Payment.create!(amount: 100)
      end
    end
  end

  def test_detects_write_cte_queries
    conn = primary_connection

    refute_atomic do
      conn.exec_query("WITH src AS (SELECT 'a' AS s) INSERT INTO orders (status) SELECT s FROM src")
      conn.exec_query("WITH src AS (SELECT 'b' AS s) INSERT INTO orders (status) SELECT s FROM src")
    end
  end

  def test_detects_writes_prefixed_with_sql_comments_like_query_logs
    conn = primary_connection

    err = assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check do
        conn.exec_query("/*application:App,controller:orders*/ INSERT INTO orders (status) VALUES ('a')")
        conn.exec_query("-- trailing note\nINSERT INTO payments (amount) VALUES (100)")
      end
    end

    assert_equal "[TXN(orders)] -> [TXN(payments)]", err.timeline.summary
    assert_match(/Timeline: \[TXN\(orders\)\] -> \[TXN\(payments\)\]/, err.message)
  end

  def test_timeline_marks_external_io_inside_transaction
    err = assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check(allow_after_external_io: true) do
        Order.create!(status: "pending")
        ActiveRecord::Base.transaction do
          Payment.create!(amount: 100)
          AtomicGuard.record_external_io!("bad_http")
        end
      end
    end

    assert_equal "[TXN(orders)] -> [IO(bad_http)!] -> [TXN(payments)]", err.timeline.summary
  end

  def test_subscriber_reuses_persistent_subscriptions_across_checks
    notifier = ActiveSupport::Notifications.notifier
    AtomicGuard.check { Order.create!(status: "warmup") }
    before_count = notifier.listeners_for("sql.active_record").size

    10.times do
      AtomicGuard.check { Order.create!(status: "loop") }
    end

    after_count = notifier.listeners_for("sql.active_record").size
    assert_equal before_count, after_count
  end

  def test_ignores_read_only_cte_even_with_write_keyword_in_string_literal
    conn = primary_connection

    assert_atomic do
      conn.exec_query("WITH src AS (SELECT 'UPDATE orders SET status = 1' AS s) SELECT * FROM src")
      Order.create!(status: "only_real_write")
    end
  end

  def test_isolates_events_from_other_threads
    ready = Queue.new
    done = Queue.new
    worker_error = nil

    worker = Thread.new do
      ready.pop
      Ledger.create!(delta: 1)
      Ledger.create!(delta: 2)
    rescue StandardError => e
      worker_error = e
    ensure
      done.push(true)
    end

    assert_atomic do
      Order.create!(status: "main_thread_only")
      ready.push(true)
      done.pop
    end

    worker.join
    assert_nil worker_error
  end

  def test_nested_check_detects_outer_plus_inner_separate_writes
    refute_atomic do
      Order.create!(status: "outer")
      AtomicGuard.check do
        Payment.create!(amount: 100)
      end
    end
  end

  def test_nested_check_with_saga_opt_in_does_not_fail_outer_strict_boundary
    assert_atomic do
      AtomicGuard.check(allow_after_external_io: true) do
        Order.create!(status: "pending")
        AtomicGuard.record_external_io!("stripe")
        Payment.create!(amount: 100)
      end
    end
  end

  def test_nested_check_inherits_parent_ignore_tables
    assert_atomic(ignore_tables: ["audit_logs"]) do
      AtomicGuard.check do
        AuditLog.create!(event: "a")
        Order.create!(status: "paid")
        AuditLog.create!(event: "b")
      end
    end
  end

  def test_nested_check_inside_empty_outer_transaction_tracks_joined_write
    refute_atomic do
      ActiveRecord::Base.transaction do
        AtomicGuard.check do
          Order.create!(status: "inside_joined")
        end
      end
      Payment.create!(amount: 100)
    end
  end

  def test_ignore_tables_supports_strings_and_regexps
    assert_atomic(ignore_tables: ["audit_logs", /\Aactive_storage_/]) do
      AuditLog.create!(event: "started")
      Order.create!(status: "paid")
      ActiveStorageBlob.create!(key: "abc")
    end
  end

  def test_ignore_writes_supports_regexp_and_procs
    order = Order.create!(status: "init")

    assert_atomic(ignore_writes: [/SET "status" = \?/i]) do
      Order.where(id: order.id).update_all(status: "tracked")
      Payment.create!(amount: 100)
    end

    assert_atomic(ignore_writes: [->(sql:, table:) { table == "orders" && sql.include?("UPDATE") }]) do
      Order.where(id: order.id).update_all(status: "tracked2")
      Payment.create!(amount: 200)
    end

    assert_atomic(ignore_writes: [->(sql) { sql.include?("UPDATE") }]) do
      Order.where(id: order.id).update_all(status: "tracked3")
      Payment.create!(amount: 300)
    end

    refute_atomic(ignore_writes: [/sign_in_count/i]) do
      Order.where(id: order.id).update_all(status: "real_write")
      Payment.create!(amount: 400)
    end
  end

  def test_nested_check_inherits_parent_ignore_writes
    order = Order.create!(status: "init")

    assert_atomic(ignore_writes: [/UPDATE "orders"/i]) do
      AtomicGuard.check do
        Order.where(id: order.id).update_all(status: "tracked")
        Payment.create!(amount: 100)
      end
    end
  end

  def test_caller_location_resolves_app_frame_even_under_deep_stack
    cleaner = Object.new
    cleaner.define_singleton_method(:clean) do |lines|
      lines.select { |line| line.include?("atomic_guard_test.rb") }
    end
    AtomicGuard.config.backtrace_cleaner = cleaner

    recurse = lambda do |depth, &blk|
      depth <= 0 ? blk.call : recurse.call(depth - 1, &blk)
    end

    err = assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check do
        recurse.call(80) { Order.create!(status: "deep1") }
        recurse.call(80) { Payment.create!(amount: 100) }
      end
    end

    locations = err.transactions.flat_map { |t| t[:writes].map { |w| w[:location] } }
    assert(locations.all? { |loc| loc.include?("atomic_guard_test.rb") })
  end

  def test_escape_hatch_allow_multiple_transactions
    assert_atomic do
      AtomicGuard.allow_multiple_transactions do
        Order.create!(status: "a")
        Payment.create!(amount: 100)
      end
    end
  end

  def test_detects_cross_database_non_atomic_writes_even_inside_primary_transaction
    err = assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check do
        ActiveRecord::Base.transaction do
          Order.create!(status: "primary")
          Ledger.create!(delta: 100)
        end
      end
    end

    assert_equal 2, err.transactions.size
    assert_match(/ledgers/, err.message)
    assert_match(/orders/, err.message)
  end

  def test_detects_write_inside_after_commit_callback
    refute_atomic do
      OrderWithAfterCommit.create!(status: "paid")
    end
  end

  def test_on_violation_custom_proc
    captured = nil
    result = AtomicGuard.check(on_violation: ->(err) { captured = err }) do
      Order.create!(status: "a")
      Payment.create!(amount: 100)
      :returned_value
    end

    assert_equal :returned_value, result
    assert_instance_of AtomicGuard::NonAtomicError, captured
  end

  def test_rack_middleware_with_only_and_except_filters
    bad_app = lambda do |_env|
      Order.create!(status: "a")
      Payment.create!(amount: 100)
      [200, {}, ["ok"]]
    end

    mw = AtomicGuard::Middleware.new(bad_app, only: ["/orders"], except: ["/orders/health"])

    assert_raises(AtomicGuard::NonAtomicError) { mw.call("PATH_INFO" => "/orders") }
    assert_equal 200, mw.call("PATH_INFO" => "/orders/health").first
    assert_equal 200, mw.call("PATH_INFO" => "/public").first
  end
end

class NormalModeAtomicGuardTest < Minitest::Test
  include TestConnectionHelper
  include AtomicGuardSharedTests

  def setup
    AtomicGuard.reset_config!
    Order.delete_all
    Payment.delete_all
    AuditLog.delete_all
    ActiveStorageBlob.delete_all
    Ledger.delete_all
  end
end

class TransactionalFixturesModeAtomicGuardTest < Minitest::Test
  include TestConnectionHelper
  include AtomicGuardSharedTests

  def around
    AtomicGuard.reset_config!
    conn = primary_connection
    conn.begin_transaction(joinable: false, _lazy: false)
    begin
      yield
    ensure
      conn.rollback_transaction
    end
  end

  def run
    result = nil
    around { result = super }
    result
  end
end
