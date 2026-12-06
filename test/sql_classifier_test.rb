require_relative "test_helper"

class SqlClassifierTest < Minitest::Test
  def test_ignores_for_update_in_read_only_cte
    refute AtomicGuard::SqlClassifier.write_sql?(
      "WITH locked AS (SELECT * FROM orders FOR UPDATE SKIP LOCKED) SELECT * FROM locked"
    )
    refute AtomicGuard::SqlClassifier.write_sql?(
      "WITH locked AS (SELECT * FROM orders FOR NO KEY UPDATE OF orders) SELECT * FROM locked"
    )
    refute AtomicGuard::SqlClassifier.write_sql?(
      "SELECT * FROM orders WHERE id = 1 FOR UPDATE"
    )
  end

  def test_detects_write_cte_even_when_for_update_is_also_present
    sql = "WITH locked AS (SELECT id FROM orders FOR UPDATE SKIP LOCKED) " \
          "UPDATE orders SET status = 'processing' WHERE id IN (SELECT id FROM locked)"
    assert AtomicGuard::SqlClassifier.write_sql?(sql)
    assert_equal "orders", AtomicGuard::SqlClassifier.extract_table(sql)
  end

  def test_detects_comment_prefixed_writes
    assert AtomicGuard::SqlClassifier.write_sql?(
      "/*application:App,controller:orders*/ -- comment\nUPDATE orders SET status = 'paid'"
    )
    assert_equal "orders", AtomicGuard::SqlClassifier.extract_table(
      "/*application:App*/ UPDATE \"public\".\"orders\" SET status = 'paid'"
    )
  end
end
