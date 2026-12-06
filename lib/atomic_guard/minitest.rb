module AtomicGuard
  module Minitest
    def assert_atomic(**, &)
      AtomicGuard.check(**, on_violation: :raise, &)
      assert true
    rescue AtomicGuard::NonAtomicError => e
      flunk e.message
    end

    def refute_atomic(**options, &block)
      assert_raises(AtomicGuard::NonAtomicError) do
        AtomicGuard.check(**options, on_violation: :raise, &block)
      end
    end
  end
end
