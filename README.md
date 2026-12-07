# AtomicGuard

`AtomicGuard` detects non-atomic multiple database write transactions within a single request, job, or service boundary in Active Record.

While [`isolator`](https://github.com/palkan/isolator) catches non-transactional side effects *inside* a database transaction, `AtomicGuard` catches the complementary failure mode: writes accidentally *split across* multiple independent transactions (for example, calling `order.save!` and `payment.save!` without wrapping them in `ActiveRecord::Base.transaction`, or writing across two different databases thinking a single transaction covers both).

Inspired by [`go-txnproof`](https://github.com/moznion/go-txnproof).

## Scope

`AtomicGuard` specifically guards against **multiple committed write transactions inside one boundary**. It does not attempt to detect lock contention, isolation-level race conditions, or missing `requires_new: true` on nested `ActiveRecord::Rollback`.

## Features

- Detects multiple implicit (`create!`, `save!`), explicit (`ActiveRecord::Base.transaction`), bare autocommit (`update_all`, `delete_all`), and write CTE (`WITH ... INSERT/UPDATE/DELETE`) transactions inside one boundary.
- Works identically under Rails `use_transactional_fixtures` (`joinable: false` outer transactions).
- Thread-isolated: safe under multi-threaded servers and thread-parallel test suites.
- Composable nested `AtomicGuard.check` boundaries with inherited `ignore_tables` and per-boundary overrides.
- Handles nested `requires_new: true` savepoints, `ActiveRecord::Rollback`, exceptions, and `RestartParentTransaction` restarts accurately.
- Detects cross-database non-atomic writes when a single transaction spans multiple Active Record connections.
- Detects writes triggered inside `after_commit` callbacks.
- Strict by default (`allow_after_external_io = false`) to avoid false negatives; opt in to `allow_after_external_io: true` for intentional Saga splits separated by external I/O.

## Requirements

- Ruby >= 3.2
- Active Record >= 7.1

## Installation

Add to your `Gemfile`:

```ruby
group :development, :test do
  gem "atomic_guard"
end
```

## Usage

### Minitest helper (recommended starting point)

```ruby
require "atomic_guard/minitest"

class CheckoutTest < ActiveSupport::TestCase
  include AtomicGuard::Minitest

  test "checkout commits atomically" do
    assert_atomic do
      CheckoutService.new.call(cart)
    end
  end
end
```

### RSpec matcher

```ruby
require "atomic_guard/rspec"

RSpec.describe CheckoutService do
  it "commits atomically" do
    expect { described_class.new.call(cart) }.to be_atomic
  end
end
```

### Direct boundary check

```ruby
AtomicGuard.check do
  Order.create!(status: "pending")
  Payment.create!(amount: 100)
end
# => raises AtomicGuard::NonAtomicError:
# Detected 2 separate write transactions within a single atomic boundary:
#   Timeline: [TXN(orders)] -> [TXN(payments)]
#   Transaction #1 (transaction):
#     - INSERT INTO "orders" ("status") VALUES (?) RETURNING "id" (checkout_service.rb:12)
#   Transaction #2 (transaction):
#     - INSERT INTO "payments" ("amount") VALUES (?) RETURNING "id" (checkout_service.rb:13)
```

Wrap both writes in a single transaction to pass:

```ruby
AtomicGuard.check do
  ActiveRecord::Base.transaction do
    Order.create!(status: "paid")
    Payment.create!(amount: 100)
  end
end
```

### Rack Middleware (incremental adoption)

```ruby
# config/environments/test.rb
config.middleware.use AtomicGuard::Middleware,
  only: ["/orders", "/payments"],
  except: ["/orders/health"]

# If your test environment sets `config.action_dispatch.show_exceptions = :all`,
# insert before ShowExceptions so NonAtomicError is not turned into a 500 response:
# config.middleware.insert_before ActionDispatch::ShowExceptions, AtomicGuard::Middleware, only: ["/orders"]
```

### Configuration

```ruby
AtomicGuard.configure do |config|
  config.ignore_tables = ["audit_logs", /\Aactive_storage_/]
  config.ignore_writes = [
    # Skip specific background/tracking writes on otherwise-guarded tables (e.g. Devise trackable)
    /\AUPDATE [`"]?users[`"]? SET .*sign_in_count/i,
    ->(sql:, table:) { table == "users" && sql.include?("last_seen_at") }
  ]
  config.allow_after_external_io = false # default: strict
  config.on_violation = :raise # :raise, :warn, or ->(error) { ... }
end

# Optional: automatically treat Net::HTTP requests as external I/O when allow_after_external_io is enabled
AtomicGuard::Hooks::NetHttp.install!
```

### Escape hatch & Saga boundaries

```ruby
# Explicitly allow multiple transactions in a narrow scope
AtomicGuard.allow_multiple_transactions do
  Order.create!(status: "step1")
  Payment.create!(amount: 100)
end

# Opt in to Saga splits separated by external I/O (or ActiveJob / ActionMailer notifications)
AtomicGuard.check(allow_after_external_io: true) do
  Order.create!(status: "pending")
  AtomicGuard.record_external_io!("stripe_charge")
  Payment.create!(amount: 100)
end
```

## License

MIT
