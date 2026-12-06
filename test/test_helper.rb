$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "minitest/autorun"
require "active_record"
require "sqlite3"
require "tmpdir"
require "fileutils"
require "atomic_guard"
require "atomic_guard/minitest"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")

ActiveRecord::Schema.define do
  self.verbose = false

  create_table :orders do |t|
    t.string :status
  end

  create_table :payments do |t|
    t.integer :amount
  end

  create_table :audit_logs do |t|
    t.string :event
  end

  create_table :active_storage_blobs do |t|
    t.string :key
  end
end

class Order < ActiveRecord::Base; end
class Payment < ActiveRecord::Base; end
class AuditLog < ActiveRecord::Base; end
class ActiveStorageBlob < ActiveRecord::Base; end

class OrderWithAfterCommit < ActiveRecord::Base
  self.table_name = "orders"
  after_commit :record_payment, on: :create

  def record_payment
    Payment.create!(amount: 42)
  end
end

class SecondaryBase < ActiveRecord::Base
  self.abstract_class = true
end

SECONDARY_DB_DIR = Dir.mktmpdir("atomic_guard_secondary")
Minitest.after_run { FileUtils.rm_rf(SECONDARY_DB_DIR) }

SecondaryBase.establish_connection(
  adapter: "sqlite3",
  database: File.join(SECONDARY_DB_DIR, "secondary.sqlite3"),
  pool: 5
)
secondary_conn = SecondaryBase.respond_to?(:lease_connection) ? SecondaryBase.lease_connection : SecondaryBase.connection
secondary_conn.create_table(:ledgers) { |t| t.integer :delta }

class Ledger < SecondaryBase; end

module TestConnectionHelper
  def primary_connection
    ActiveRecord::Base.respond_to?(:lease_connection) ? ActiveRecord::Base.lease_connection : ActiveRecord::Base.connection
  end
end
