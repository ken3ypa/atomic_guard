require_relative "lib/atomic_guard/version"

Gem::Specification.new do |spec|
  spec.name = "atomic_guard"
  spec.version = AtomicGuard::VERSION
  spec.authors = ["Kensuke Yanase"]
  spec.email = ["kirie115@gmail.com"]

  spec.summary = "Detect non-atomic multiple database write transactions within a single boundary in Active Record"
  spec.description = <<~DESC.tr("\n", " ").strip
    AtomicGuard monitors Active Record transactions and detects when multiple independent write
    transactions commit within a single request, job, or code boundary. Works seamlessly with
    transactional fixtures, multi-database setups, write CTEs, and opt-in Saga splits.
  DESC
  spec.homepage = "https://github.com/ken3ypa/atomic_guard"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2.0"

  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir.glob("{lib,sig}/**/*") + %w[LICENSE.txt README.md CHANGELOG.md]
  spec.require_paths = ["lib"]

  spec.add_dependency "activerecord", ">= 7.1"
  spec.add_dependency "activesupport", ">= 7.1"
end
