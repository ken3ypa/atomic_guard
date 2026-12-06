module AtomicGuard
  module Hooks
    module NetHttp
      def self.install!
        require "net/http"
        return if ::Net::HTTP.ancestors.include?(Patch)

        ::Net::HTTP.prepend(Patch)
      end

      module Patch
        def request(req, body = nil, &)
          AtomicGuard.record_external_io!("net_http:#{req.method}")
          super
        end
      end
    end
  end
end
