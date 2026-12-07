require_relative "test_helper"

class TodoRatchetTest < Minitest::Test
  def setup
    AtomicGuard.reset_config!
    @tmp_dir = Dir.mktmpdir("atomic_guard_todo")
    @todo_path = File.join(@tmp_dir, "atomic_guard_todo.yml")
  end

  def teardown
    AtomicGuard.reset_config!
    FileUtils.rm_rf(@tmp_dir)
  end

  def test_ratchet_generates_baseline_and_blocks_regressions_and_new_splits
    record_baseline!

    saved = YAML.safe_load_file(@todo_path)
    assert_equal ["POST /legacy_three", "POST /legacy_two"], saved.keys
    assert_equal 2, saved["POST /legacy_two"]["max_transactions"]
    assert_equal 3, saved["POST /legacy_three"]["max_transactions"]

    configure_todo(update: false)

    AtomicGuard.check(name: "POST /legacy_two") { run_writes(2) }

    regression = assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check(name: "POST /legacy_two") { run_writes(3) }
    end
    assert_equal "POST /legacy_two", regression.boundary_name
    assert_equal 2, regression.allowed_max
    assert_equal 3, regression.transactions.size
    assert_match(/allowed max_transactions: 2/, regression.message)

    assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check(name: "POST /brand_new") { run_writes(2) }
    end
  end

  def test_ratchet_shrinks_and_removes_fixed_entries_while_preserving_unrun_ones
    record_baseline!

    configure_todo(update: true)
    AtomicGuard.check(name: "POST /legacy_two") do
      ActiveRecord::Base.transaction { run_writes(2) }
    end
    AtomicGuard.save_todo!

    updated = YAML.safe_load_file(@todo_path)
    assert_equal ["POST /legacy_three"], updated.keys
    assert_equal 3, updated["POST /legacy_three"]["max_transactions"]
  end

  def test_middleware_normalizes_numeric_and_uuid_paths_for_todo_ratchet
    configure_todo(update: true)

    app = lambda do |_env|
      run_writes(2)
      [200, {}, ["ok"]]
    end
    mw = AtomicGuard::Middleware.new(app)

    mw.call("REQUEST_METHOD" => "PUT", "PATH_INFO" => "/orders/123")
    mw.call("REQUEST_METHOD" => "PUT", "PATH_INFO" => "/orders/550e8400-e29b-41d4-a716-446655440000")
    AtomicGuard.save_todo!

    saved = YAML.safe_load_file(@todo_path)
    assert_equal ["PUT /orders/:id"], saved.keys
    assert_equal 2, saved["PUT /orders/:id"]["max_transactions"]

    configure_todo(update: false)
    assert_equal 200, mw.call("REQUEST_METHOD" => "PUT", "PATH_INFO" => "/orders/999").first
  end

  def test_catches_violation_in_earlier_saga_segment_even_when_later_segment_is_single
    err = assert_raises(AtomicGuard::NonAtomicError) do
      AtomicGuard.check(allow_after_external_io: true) do
        Order.create!(status: "first")
        Payment.create!(amount: 100)
        AtomicGuard.record_external_io!("stripe")
        Order.create!(status: "after_io")
      end
    end

    assert_equal 2, err.transactions.size
    assert_equal "[TXN(orders)] -> [TXN(payments)] -> [IO(stripe)] -> [TXN(orders)]", err.timeline.summary
  end

  private

  def configure_todo(update:)
    AtomicGuard.reset_config!
    AtomicGuard.configure do |config|
      config.todo_file = @todo_path
      config.update_todo = update
    end
  end

  def record_baseline!
    configure_todo(update: true)
    AtomicGuard.check(name: "POST /legacy_two") { run_writes(2) }
    AtomicGuard.check(name: "POST /legacy_two") { Order.count }
    AtomicGuard.check(name: "POST /legacy_three") { run_writes(3) }
    AtomicGuard.check(name: "POST /clean") { Order.create!(status: "clean") }
    AtomicGuard.save_todo!
  end

  def run_writes(count)
    count.times { |i| Order.create!(status: "step_#{i}") }
  end
end
