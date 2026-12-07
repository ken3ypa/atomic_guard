module AtomicGuard
  class NonAtomicError < StandardError
    attr_reader :transactions, :timeline, :boundary_name, :allowed_max

    def initialize(transactions, timeline: nil, boundary_name: nil, allowed_max: 1)
      @transactions = transactions
      @timeline = timeline
      @boundary_name = boundary_name
      @allowed_max = allowed_max
      super(build_message)
    end

    private

    def build_message
      scope = @boundary_name ? "'#{@boundary_name}'" : "a single atomic boundary"
      limit = @allowed_max > 1 ? " (allowed max_transactions: #{@allowed_max})" : ""
      lines = ["Detected #{@transactions.size} separate write transactions within #{scope}#{limit}:"]
      lines << "  Timeline: #{@timeline.summary}" if @timeline && !@timeline.events.empty?
      @transactions.each_with_index do |entry, idx|
        lines << "  Transaction ##{idx + 1} (#{entry[:kind]}):"
        entry[:writes].each do |w|
          lines << "    - #{w[:sql]} (#{w[:location]})"
        end
      end
      lines.join("\n")
    end
  end
end
