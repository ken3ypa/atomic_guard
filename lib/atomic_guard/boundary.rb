require "active_record"

module AtomicGuard
  class Boundary
    attr_reader :name, :ignore_tables, :ignore_writes, :allow_after_external_io, :on_violation, :timeline

    def initialize(config:, name: nil, overrides: {})
      @name = name
      @ignore_tables = overrides.fetch(:ignore_tables, config.ignore_tables)
      @ignore_writes = overrides.fetch(:ignore_writes, config.ignore_writes)
      @allow_after_external_io = overrides.fetch(:allow_after_external_io, config.allow_after_external_io)
      @on_violation = overrides.fetch(:on_violation, config.on_violation)
      @backtrace_cleaner = config.backtrace_cleaner
      @external_io_notifications = config.external_io_notifications
      @todo_store = config.todo_store
      @update_todo = config.update_todo?
      @parent = nil
      @baseline_by_conn = {}.compare_by_identity
      @frames_by_conn = Hash.new { |h, k| h[k] = [] }.compare_by_identity
      @timeline = EffectTimeline.new
    end

    def run
      Subscriber.ensure_subscribed!(@external_io_notifications)
      snapshot_baselines!
      stack = (Thread.current[:atomic_guard_boundaries] ||= [])
      @parent = stack.last
      stack.push(self)

      result = yield
      violation = evaluate_violation
      handle_violation(violation) if violation
      writes = @timeline.all_writes
      @parent.record_nested_writes(writes) if @parent && !violation && !writes.empty?
      result
    ensure
      stack&.pop
    end

    def record_external_io!(label)
      @timeline.record_external_io(
        label: label,
        inside_transaction: open_transaction_inside_boundary?
      )
    end

    def handle_external_io_notification(event_name)
      return unless @external_io_notifications.include?(event_name)

      record_external_io!(event_name)
    end

    def record_nested_writes(writes)
      return if AtomicGuard.allowed?

      @timeline.record_transaction(kind: :nested_boundary, writes: writes)
    end

    def record_joined_write(conn, txn, write_info)
      return if AtomicGuard.allowed?

      base = baseline_for(conn)
      if base[:joinable] && txn.equal?(base[:txn])
        @parent&.record_joined_write(conn, txn, write_info)
        return
      end

      append_write_to_frame(conn, transaction_key(txn), write_info)
    end

    def handle_sql(payload)
      return if skip_sql_payload?(payload)

      sql = payload[:sql].to_s
      return unless SqlClassifier.write_sql?(sql)

      table = SqlClassifier.extract_table(sql)
      return if ignored_table?(table) || ignored_write?(sql, table)

      conn = payload[:connection]
      return unless conn

      record_sql_write(conn, { sql: sql, table: table, location: caller_location })
    end

    def handle_transaction(payload)
      return if AtomicGuard.allowed?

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

    private

    def evaluate_violation
      worst = @timeline.worst_segment_transactions(allow_after_external_io: @allow_after_external_io)
      count = worst.size

      if @todo_store && @name && @update_todo
        @todo_store.record_observation(name: @name, count: count, timeline_summary: @timeline.summary)
        return nil
      end

      allowed_max = @todo_store && @name ? @todo_store.max_transactions_for(@name) : 1
      return nil unless count > allowed_max

      NonAtomicError.new(worst, timeline: @timeline, boundary_name: @name, allowed_max: allowed_max)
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

    def skip_sql_payload?(payload)
      AtomicGuard.allowed? ||
        payload[:name] == "SCHEMA" || payload[:name] == "TRANSACTION" || payload[:cached]
    end

    def record_sql_write(conn, write_info)
      base = baseline_for(conn)
      txn = conn.current_transaction

      unless txn.joinable?
        @timeline.record_transaction(kind: :autocommit, writes: [write_info])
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

    def handle_commit(conn, frames, txn_id)
      idx = frames.rindex { |f| f[:txn_id] == txn_id }
      writes = idx ? frames.slice!(idx..).flat_map { |f| f[:writes] } : []

      current = conn.current_transaction
      base = baseline_for(conn)
      if !current.joinable? || current.equal?(base[:txn])
        all_writes = frames.flat_map { |f| f[:writes] } + writes
        frames.clear
        @timeline.record_transaction(kind: :transaction, writes: all_writes) unless all_writes.empty?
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

    def ignored_table?(table)
      return false unless table

      @ignore_tables.any? do |matcher|
        case matcher
        when Regexp then matcher.match?(table)
        else matcher.to_s == table
        end
      end
    end

    def ignored_write?(sql, table)
      @ignore_writes.any? do |matcher|
        case matcher
        when Regexp
          matcher.match?(sql)
        else
          write_matcher_matches?(matcher, sql, table)
        end
      end
    end

    def write_matcher_matches?(matcher, sql, table)
      return false unless matcher.respond_to?(:call)

      params = matcher.respond_to?(:parameters) ? matcher.parameters : matcher.method(:call).parameters
      if params.any? { |type, _| %i[key keyreq keyrest].include?(type) }
        !!matcher.call(sql: sql, table: table)
      else
        !!matcher.call(sql)
      end
    end

    def caller_location
      if @backtrace_cleaner
        cleaned = @backtrace_cleaner.clean(caller(3) || [])
        return cleaned.first if cleaned.first
      end

      locations = caller_locations(3) || []
      cleaned = locations.reject do |loc|
        path = loc.path.to_s
        path.include?("/atomic_guard/") || path.include?("/gems/") || path.include?("<internal:")
      end
      loc = cleaned.first || locations.first
      loc ? "#{File.basename(loc.path)}:#{loc.lineno}" : "unknown"
    end
  end
end
