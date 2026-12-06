require_relative "test_helper"
require "rspec/expectations"
require "atomic_guard/rspec"

class RSpecMatcherTest < Minitest::Test
  include RSpec::Matchers
  include AtomicGuard::RSpec

  def setup
    AtomicGuard.reset_config!
  end

  def test_be_atomic_passes_for_single_transaction
    expect do
      ActiveRecord::Base.transaction do
        Order.create!(status: "paid")
        Payment.create!(amount: 100)
      end
    end.to be_atomic
    assert true
  end

  def test_be_atomic_fails_for_multiple_transactions
    err = assert_raises(RSpec::Expectations::ExpectationNotMetError) do
      expect do
        Order.create!(status: "a")
        Payment.create!(amount: 100)
      end.to be_atomic
    end

    assert_match(/Detected 2 separate write transactions/, err.message)
  end

  def test_not_to_be_atomic_passes_for_multiple_transactions
    expect do
      Order.create!(status: "a")
      Payment.create!(amount: 100)
    end.not_to be_atomic
    assert true
  end

  def test_be_atomic_forwards_options
    expect do
      AuditLog.create!(event: "start")
      Order.create!(status: "paid")
    end.to be_atomic(ignore_tables: ["audit_logs"])
    assert true
  end
end
