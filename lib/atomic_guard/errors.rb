module AtomicGuard
  class NonAtomicError < StandardError
    attr_reader :transactions, :timeline

    def initialize(transactions, timeline: nil)
      @transactions = transactions
      @timeline = timeline
      super(build_message(transactions, timeline))
    end

    private

    def build_message(transactions, timeline)
      lines = ["Detected #{transactions.size} separate write transactions within a single atomic boundary:"]
      lines << "  Timeline: #{timeline.summary}" if timeline && !timeline.events.empty?
      transactions.each_with_index do |entry, idx|
        lines << "  Transaction ##{idx + 1} (#{entry[:kind]}):"
        entry[:writes].each do |w|
          lines << "    - #{w[:sql]} (#{w[:location]})"
        end
      end
      lines.join("\n")
    end
  end
end
