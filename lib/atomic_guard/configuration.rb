module AtomicGuard
  class Configuration
    attr_accessor :ignore_tables, :ignore_writes, :allow_after_external_io, :on_violation, :backtrace_cleaner,
                  :external_io_notifications, :todo_file
    attr_writer :update_todo

    def initialize
      @ignore_tables = []
      @ignore_writes = []
      @allow_after_external_io = false
      @on_violation = :raise
      @backtrace_cleaner = nil
      @external_io_notifications = %w[enqueue.active_job deliver.action_mailer]
      @todo_file = nil
      @update_todo = nil
      @todo_store = nil
      @todo_store_path = nil
    end

    def update_todo?
      return @update_todo unless @update_todo.nil?

      ENV.fetch("ATOMIC_GUARD_UPDATE_TODO", nil) == "1"
    end

    def todo_store
      return nil unless @todo_file

      if @todo_store.nil? || @todo_store_path != @todo_file.to_s
        @todo_store_path = @todo_file.to_s
        @todo_store = TodoStore.new(@todo_store_path)
      end
      @todo_store
    end
  end
end
