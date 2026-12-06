require "active_support/notifications"

module AtomicGuard
  module Subscriber
    @mutex = Mutex.new
    @core_subscribed = false
    @io_events = {}

    class << self
      def ensure_subscribed!(external_io_notifications = [])
        return if @core_subscribed && external_io_notifications.all? { |e| @io_events.key?(e) }

        @mutex.synchronize do
          subscribe_core unless @core_subscribed
          external_io_notifications.each do |event_name|
            next if @io_events.key?(event_name)

            @io_events[event_name] = ActiveSupport::Notifications.subscribe(event_name) do |*|
              AtomicGuard.current_boundary&.handle_external_io_notification(event_name)
            end
          end
        end
      end

      def subscribed_io_events
        @io_events.keys
      end

      private

      def subscribe_core
        ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
          AtomicGuard.current_boundary&.handle_sql(payload)
        end
        ActiveSupport::Notifications.subscribe("transaction.active_record") do |*, payload|
          AtomicGuard.current_boundary&.handle_transaction(payload)
        end
        @core_subscribed = true
      end
    end
  end
end
