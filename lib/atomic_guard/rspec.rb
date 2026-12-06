require "rspec/expectations"

module AtomicGuard
  module RSpec
    def be_atomic(**options)
      Matcher.new(options)
    end

    class Matcher
      def initialize(options)
        @options = options
        @error = nil
      end

      def supports_block_expectations?
        true
      end

      def matches?(block)
        unless block.respond_to?(:call)
          raise ArgumentError,
                "be_atomic requires a block expectation (expect { ... }.to be_atomic)"
        end

        AtomicGuard.check(**@options, on_violation: :raise, &block)
        true
      rescue AtomicGuard::NonAtomicError => e
        @error = e
        false
      end

      def failure_message
        @error ? @error.message : "expected block to execute atomically"
      end

      def failure_message_when_negated
        "expected block to execute multiple write transactions, but it was atomic"
      end
    end
  end
end

if defined?(RSpec) && RSpec.respond_to?(:configure)
  RSpec.configure do |config|
    config.include AtomicGuard::RSpec
  end
end
