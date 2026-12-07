require_relative "atomic_guard/version"
require_relative "atomic_guard/errors"
require_relative "atomic_guard/configuration"
require_relative "atomic_guard/sql_classifier"
require_relative "atomic_guard/effect_timeline"
require_relative "atomic_guard/todo_store"
require_relative "atomic_guard/subscriber"
require_relative "atomic_guard/boundary"
require_relative "atomic_guard/middleware"
require_relative "atomic_guard/hooks/net_http"
require_relative "atomic_guard/railtie" if defined?(Rails::Railtie)

module AtomicGuard
  @exit_hook_installed = false

  class << self
    def config
      @config ||= Configuration.new
    end

    def configure
      yield(config)
      install_exit_hook! if config.todo_file && config.update_todo?
    end

    def reset_config!
      @config = Configuration.new
    end

    def check(name: nil, ignore_tables: nil, ignore_writes: nil, allow_after_external_io: nil, on_violation: nil, &)
      return yield if allowed?

      install_exit_hook! if config.todo_file && config.update_todo?

      defaults = current_boundary || config
      overrides = {
        ignore_tables: ignore_tables.nil? ? defaults.ignore_tables : ignore_tables,
        ignore_writes: ignore_writes.nil? ? defaults.ignore_writes : ignore_writes,
        allow_after_external_io: allow_after_external_io.nil? ? defaults.allow_after_external_io : allow_after_external_io,
        on_violation: on_violation.nil? ? defaults.on_violation : on_violation
      }

      Boundary.new(config: config, name: name, overrides: overrides).run(&)
    end

    alias atomic check

    def save_todo!
      config.todo_store&.save!
    end

    def allow_multiple_transactions
      prev = Thread.current[:atomic_guard_allowed]
      Thread.current[:atomic_guard_allowed] = true
      yield
    ensure
      Thread.current[:atomic_guard_allowed] = prev
    end

    def allowed?
      !!Thread.current[:atomic_guard_allowed]
    end

    def record_external_io!(label = "external_io")
      current_boundary&.record_external_io!(label)
    end

    def current_boundary
      Thread.current[:atomic_guard_boundaries]&.last
    end

    private

    def install_exit_hook!
      return if @exit_hook_installed

      @exit_hook_installed = true
      at_exit { save_todo! }
    end
  end
end
