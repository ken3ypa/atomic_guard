module AtomicGuard
  class Railtie < ::Rails::Railtie
    initializer "atomic_guard.configure" do
      AtomicGuard.config.backtrace_cleaner ||= ::Rails.backtrace_cleaner
    end
  end
end
