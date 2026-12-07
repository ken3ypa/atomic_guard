module AtomicGuard
  class EffectTimeline
    Event = Data.define(:type, :kind, :writes, :label, :inside_transaction)

    attr_reader :events

    def initialize
      @events = []
    end

    def record_transaction(kind:, writes:)
      @events << Event.new(
        type: :txn,
        kind: kind,
        writes: writes.dup,
        label: nil,
        inside_transaction: false
      )
    end

    def record_external_io(label:, inside_transaction:)
      @events << Event.new(
        type: :external_io,
        kind: :io,
        writes: [],
        label: label.to_s,
        inside_transaction: inside_transaction
      )
    end

    def all_writes
      @events.select { |e| e.type == :txn }.flat_map(&:writes)
    end

    def current_segment_transactions(allow_after_external_io:)
      segments(allow_after_external_io: allow_after_external_io).last || []
    end

    def worst_segment_transactions(allow_after_external_io:)
      all = segments(allow_after_external_io: allow_after_external_io)
      all.max_by(&:size) || []
    end

    def segments(allow_after_external_io:)
      result = [[]]
      @events.each do |event|
        if event.type == :txn
          result.last << { kind: event.kind, writes: event.writes }
        elsif allow_after_external_io && event.type == :external_io && !event.inside_transaction
          result << [] unless result.last.empty?
        end
      end
      result
    end

    def summary
      @events.map do |event|
        if event.type == :txn
          tables = event.writes.filter_map { |w| w[:table] }.uniq
          label = tables.empty? ? event.kind.to_s : tables.join(",")
          "[TXN(#{label})]"
        else
          suffix = event.inside_transaction ? "!" : ""
          "[IO(#{event.label})#{suffix}]"
        end
      end.join(" -> ")
    end
  end
end
