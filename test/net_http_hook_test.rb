require_relative "test_helper"
require "net/http"

class NetHttpHookTest < Minitest::Test
  include AtomicGuard::Minitest

  def setup
    AtomicGuard.reset_config!
    AtomicGuard::Hooks::NetHttp.install!
  end

  def test_install_is_idempotent
    before_count = Net::HTTP.ancestors.count { |a| a == AtomicGuard::Hooks::NetHttp::Patch }
    AtomicGuard::Hooks::NetHttp.install!
    after_count = Net::HTTP.ancestors.count { |a| a == AtomicGuard::Hooks::NetHttp::Patch }

    assert_equal 1, before_count
    assert_equal 1, after_count
  end

  def test_net_http_request_records_external_io_for_saga_opt_in
    http = Net::HTTP.new("example.com", 443)
    http.define_singleton_method(:started?) { true }
    http.define_singleton_method(:transport_request) { |_req| :fake_response }

    req = Net::HTTP::Post.new("/charges")

    assert_atomic(allow_after_external_io: true) do
      Order.create!(status: "pending")
      assert_equal :fake_response, http.request(req)
      Payment.create!(amount: 100)
    end

    refute_atomic(allow_after_external_io: false) do
      Order.create!(status: "pending")
      http.request(req)
      Payment.create!(amount: 100)
    end
  end
end
