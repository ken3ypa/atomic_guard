module AtomicGuard
  module SqlClassifier
    LEADING_COMMENT_PATTERN = %r{\A(?:\s|--[^\n]*\n|/\*.*?\*/)+}m
    FOR_UPDATE_PATTERN = /\bFOR\s+(?:NO\s+KEY\s+)?UPDATE\b/i
    WRITE_SQL_PATTERN = /\A(?:INSERT|UPDATE|DELETE|REPLACE|MERGE)\b/i
    CTE_START_PATTERN = /\AWITH\b/i
    CTE_WRITE_PATTERN = /
      \b(?:
        INSERT\s+(?:OR\s+\w+\s+)?INTO |
        UPDATE\s+(?:OR\s+\w+\s+)? |
        DELETE\s+FROM |
        REPLACE\s+INTO |
        MERGE\s+INTO
      )\b
    /ix
    TABLE_EXTRACT_PATTERNS = [
      /\bINSERT\s+(?:OR\s+\w+\s+)?INTO\s+[`"\[]?(?:[`"\[]?\w+[`"\]]?\.)?[`"\[]?(\w+)[`"\]]?/i,
      /\bUPDATE\s+(?:OR\s+\w+\s+)?[`"\[]?(?:[`"\[]?\w+[`"\]]?\.)?[`"\[]?(\w+)[`"\]]?/i,
      /\bDELETE\s+FROM\s+[`"\[]?(?:[`"\[]?\w+[`"\]]?\.)?[`"\[]?(\w+)[`"\]]?/i,
      /\bREPLACE\s+INTO\s+[`"\[]?(?:[`"\[]?\w+[`"\]]?\.)?[`"\[]?(\w+)[`"\]]?/i,
      /\bMERGE\s+INTO\s+[`"\[]?(?:[`"\[]?\w+[`"\]]?\.)?[`"\[]?(\w+)[`"\]]?/i
    ].freeze

    module_function

    def write_sql?(sql)
      trimmed = strip_leading_comments(sql)
      return true if WRITE_SQL_PATTERN.match?(trimmed)
      return false unless CTE_START_PATTERN.match?(trimmed)

      CTE_WRITE_PATTERN.match?(strip_non_write_clauses(trimmed))
    end

    def extract_table(sql)
      cleaned = strip_non_write_clauses(sql)
      TABLE_EXTRACT_PATTERNS.each do |pattern|
        match = pattern.match(cleaned)
        return match[1] if match
      end
      nil
    end

    def strip_leading_comments(sql)
      sql.sub(LEADING_COMMENT_PATTERN, "")
    end

    def strip_non_write_clauses(sql)
      sql
        .gsub(/--[^\n]*/, " ")
        .gsub(%r{/\*.*?\*/}m, " ")
        .gsub(/'(?:''|[^'])*'/, "''")
        .gsub(FOR_UPDATE_PATTERN, " ")
    end
  end
end
