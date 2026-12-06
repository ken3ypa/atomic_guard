module AtomicGuard
  class Middleware
    def initialize(app, only: nil, except: nil, **options)
      @app = app
      @only = Array(only) if only
      @except = Array(except) if except
      @options = options
    end

    def call(env)
      return @app.call(env) unless guard_path?(env["PATH_INFO"].to_s)

      AtomicGuard.check(**@options) { @app.call(env) }
    end

    private

    def guard_path?(path)
      return false if @only&.none? { |matcher| path_matches?(matcher, path) }
      return false if @except&.any? { |matcher| path_matches?(matcher, path) }

      true
    end

    def path_matches?(matcher, path)
      case matcher
      when Regexp then matcher.match?(path)
      else path.start_with?(matcher.to_s)
      end
    end
  end
end
