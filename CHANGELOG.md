# Changelog

## 0.1.0 - Unreleased

- Initial implementation of `AtomicGuard.check` / `AtomicGuard.atomic`.
- Thread-isolated tracking and composable nested `AtomicGuard.check` boundaries.
- Support for normal execution, Rails `use_transactional_fixtures`, nested `requires_new` savepoints, `RestartParentTransaction`, bare autocommit writes, write CTEs (`WITH ... INSERT/UPDATE/DELETE`), `after_commit` writes, and multi-database detection.
- Strict default (`allow_after_external_io = false`) with opt-in Saga split allowance across external I/O (`enqueue.active_job`, `deliver.action_mailer`, optional `Net::HTTP` hook, and `AtomicGuard.record_external_io!`).
- Rack middleware (`AtomicGuard::Middleware`) with `only:`/`except:` path filtering, Minitest helpers (`assert_atomic`/`refute_atomic`), RSpec matcher (`be_atomic`), and Rails Railtie.
- Configurable `ignore_tables` (String/Regexp) and `ignore_writes` (Regexp/Proc) filters.
- Ratchet todo support (`todo_file` + `ATOMIC_GUARD_UPDATE_TODO=1`) with automatic numeric/UUID path normalization in `AtomicGuard::Middleware`.
