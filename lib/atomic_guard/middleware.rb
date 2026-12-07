module AtomicGuard
  class Middleware
    UUID_SEGMENT = %r{/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(?=/|\z)}i
    NUMERIC_SEGMENT = %r{/\d+(?=/|\z)}

    def initialize(app, only: nil, except: nil, path_normalizer: nil, **options)
      @app = app
      @only = Array(only) if only
      @except = Array(except) if except
      @path_normalizer = path_normalizer
      @options = options
    end

    def call(env)
      path = env["PATH_INFO"].to_s
      return @app.call(env) unless guard_path?(path)

      boundary_name = build_boundary_name(env, path)
      AtomicGuard.check(name: boundary_name, **@options) { @app.call(env) }
    end

    private

    def build_boundary_name(env, path)
      method = env["REQUEST_METHOD"].to_s.upcase
      normalized = normalize_path(path)
      method.empty? ? normalized : "#{method} #{normalized}"
    end

    def normalize_path(path)
      return @path_normalizer.call(path) if @path_normalizer

      path.gsub(UUID_SEGMENT, "/:id").gsub(NUMERIC_SEGMENT, "/:id")
    end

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
