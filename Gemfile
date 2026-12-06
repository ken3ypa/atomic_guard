source "https://rubygems.org"

gemspec

if (ar_version = ENV.fetch("ACTIVERECORD_VERSION", nil)) && !ar_version.empty?
  gem "activerecord", ar_version
  gem "activesupport", ar_version
end

group :development, :test do
  gem "minitest", ">= 5.0"
  gem "rake", ">= 13.0"
  gem "rspec-expectations", ">= 3.12"
  gem "rubocop", ">= 1.70"
  gem "sqlite3", ">= 2.0"
end
