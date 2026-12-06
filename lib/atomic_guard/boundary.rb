require "active_support/notifications"
require "active_record"

module AtomicGuard
  class Boundary
    attr_reader :ignore_tables, :allow_after_external_io, :on_violation, :timeline

    def initialize(ignore_tables:, allow_after_external_io:, on_violation:, backtrace_cleaner:, external_io_notifications:)
      @ignore_tables = ignore_tables
      @allow_after_external_io = allow_after_external_io
      @on_violation = on_violation
      @backtrace_cleaner = backtrace_cleaner
      @external_io_notifications = external_io_notifications
      @owner_thread = nil
      @parent = nil
      @baseline_by_conn = {}.compare_by_identity
      @frames_by_conn = Hash.new { |h, k| h[k] = [] }.compare_by_identity
      @timeline = EffectTimeline.new
      @violation = nil
    end

    def run
      @owner_thread = Thread.current
      snapshot_baselines!
      stack = (Thread.current[:atomic_guard_boundaries] ||= [])
      @parent = stack.last
      stack.push(self)

      subs = subscribe_notifications
      result = yield
      handle_violation(@violation) if @violation
      writes = @timeline.all_writes
      @parent.record_nested_writes(writes) if @parent && !@violation && !writes.empty?
      result
    ensure
      subs&.each { |sub| ActiveSupport::Notifications.unsubscribe(sub) }
      stack&.pop
    end

    def record_external_io!(label)
      return unless active_on_current_thread?

      @timeline.record_external_io(
        label: label,
        inside_transaction: open_transaction_inside_boundary?
      )
    end

    def record_nested_writes(writes)
      return if @violation || AtomicGuard.allowed?

      record_committed_transaction(:nested_boundary, writes)
    end

    def record_joined_write(conn, txn, write_info)
      return if @violation || AtomicGuard.allowed?

      base = baseline_for(conn)
      if base[:joinable] && txn.equal?(base[:txn])
        @parent&.record_joined_write(conn, txn, write_info)
        return
      end

      append_write_to_frame(conn, transaction_key(txn), write_info)
    end

    private

    def subscribe_notifications
      subs = []
      subs << ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| handle_sql(payload) }
      subs << ActiveSupport::Notifications.subscribe("transaction.active_record") { |*, payload| handle_transaction(payload) }

      @external_io_notifications.each do |event_name|
        subs << ActiveSupport::Notifications.subscribe(event_name) do |*|
          record_external_io!(event_name) if active_on_current_thread?
        end
      end

      subs
    end

    def active_on_current_thread?
      return false unless Thread.current.equal?(@owner_thread)

      stack = Thread.current[:atomic_guard_boundaries]
      stack&.last.equal?(self)
    end

    def handle_violation(error)
      case @on_violation
      when :warn
        warn "[AtomicGuard] #{error.message}"
      when Proc
        @on_violation.call(error)
      else
        raise error
      end
    end

    def snapshot_baselines!
      each_active_connection do |conn|
        txn = conn.current_transaction
        @baseline_by_conn[conn] = { txn: txn, joinable: txn.joinable? }
      end
    end

    def each_active_connection
      handler = ActiveRecord::Base.connection_handler
      pools = handler.respond_to?(:connection_pool_list) ? handler.connection_pool_list(:all) : []
      pools.each do |pool|
        next unless pool.active_connection?

        conn = pool.respond_to?(:lease_connection) ? pool.lease_connection : pool.connection
        yield conn
      end
    end

    def open_transaction_inside_boundary?
      return true if @frames_by_conn.values.any? { |frames| frames.any? { |f| !f[:writes].empty? } }

      found = false
      each_active_connection do |conn|
        txn = conn.current_transaction
        base = baseline_for(conn)
        if txn.joinable? && !txn.equal?(base[:txn])
          found = true
          break
        end
      end
      found
    end

    def baseline_for(conn)
      @baseline_by_conn[conn] ||= { txn: nil, joinable: false }
    end

    def handle_sql(payload)
      return unless active_on_current_thread?
      return if skip_sql_payload?(payload)

      sql = payload[:sql].to_s
      return unless SqlClassifier.write_sql?(sql)

      table = SqlClassifier.extract_table(sql)
      return if ignored_table?(table)

      conn = payload[:connection]
      return unless conn

      record_sql_write(conn, { sql: sql, table: table, location: caller_location })
    end

    def skip_sql_payload?(payload)
      @violation || AtomicGuard.allowed? ||
        payload[:name] == "SCHEMA" || payload[:name] == "TRANSACTION" || payload[:cached]
    end

    def record_sql_write(conn, write_info)
      base = baseline_for(conn)
      txn = conn.current_transaction

      unless txn.joinable?
        record_committed_transaction(:autocommit, [write_info])
        return
      end

      if base[:joinable] && txn.equal?(base[:txn])
        @parent&.record_joined_write(conn, txn, write_info)
        return
      end

      append_write_to_frame(conn, transaction_key(txn), write_info)
    end

    def append_write_to_frame(conn, txn_id, write_info)
      frames = @frames_by_conn[conn]
      frame = frames.find { |f| f[:txn_id] == txn_id }
      unless frame
        frame = { txn_id: txn_id, writes: [] }
        frames << frame
      end
      frame[:writes] << write_info
    end

    def handle_transaction(payload)
      return unless active_on_current_thread?
      return if @violation || AtomicGuard.allowed?

      conn = payload[:connection]
      return unless conn

      frames = @frames_by_conn[conn]
      txn_id = payload[:transaction].object_id

      case payload[:outcome]
      when :restart
        frames.clear
      when :rollback
        idx = frames.rindex { |f| f[:txn_id] == txn_id }
        frames.slice!(idx..) if idx
      when :commit
        handle_commit(conn, frames, txn_id)
      end
    end

    def handle_commit(conn, frames, txn_id)
      idx = frames.rindex { |f| f[:txn_id] == txn_id }
      writes = idx ? frames.slice!(idx..).flat_map { |f| f[:writes] } : []

      current = conn.current_transaction
      base = baseline_for(conn)
      if !current.joinable? || current.equal?(base[:txn])
        all_writes = frames.flat_map { |f| f[:writes] } + writes
        frames.clear
        record_committed_transaction(:transaction, all_writes) unless all_writes.empty?
      elsif !writes.empty?
        append_writes_to_parent(frames, transaction_key(current), writes)
      end
    end

    def append_writes_to_parent(frames, parent_id, writes)
      parent = frames.find { |f| f[:txn_id] == parent_id }
      unless parent
        parent = { txn_id: parent_id, writes: [] }
        frames << parent
      end
      parent[:writes].concat(writes)
    end

    def transaction_key(txn)
      txn.respond_to?(:user_transaction) ? txn.user_transaction.object_id : txn.object_id
    end

    def record_committed_transaction(kind, writes)
      @timeline.record_transaction(kind: kind, writes: writes)
      segment = @timeline.current_segment_transactions(allow_after_external_io: @allow_after_external_io)
      return unless segment.size > 1

      @violation = NonAtomicError.new(segment, timeline: @timeline)
    end

    def ignored_table?(table)
      return false unless table

      @ignore_tables.any? do |matcher|
        case matcher
        when Regexp then matcher.match?(table)
        else matcher.to_s == table
        end
      end
    end

    def caller_location
      if @backtrace_cleaner
        cleaned = @backtrace_cleaner.clean(caller(3, 60) || [])
        return cleaned.first if cleaned.first
      end

      locations = caller_locations(3, 60) || []
      cleaned = locations.reject do |loc|
        path = loc.path.to_s
        path.include?("/atomic_guard/") || path.include?("/gems/") || path.include?("<internal:")
      end
      loc = cleaned.first || locations.first
      loc ? "#{File.basename(loc.path)}:#{loc.lineno}" : "unknown"
    end
  end
end
