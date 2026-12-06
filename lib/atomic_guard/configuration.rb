module AtomicGuard
  class Configuration
    attr_accessor :ignore_tables, :allow_after_external_io, :on_violation, :backtrace_cleaner, :external_io_notifications

    def initialize
      @ignore_tables = []
      @allow_after_external_io = false
      @on_violation = :raise
      @backtrace_cleaner = nil
      @external_io_notifications = %w[enqueue.active_job deliver.action_mailer]
    end
  end
end
