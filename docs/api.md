# API reference

The API installed by `install.sql`: nine scalar functions, twenty-five stored procedures
and two discovery views. See [README](../README.md) for installation and platform notes.

Call scalar functions with `SET` or `SELECT`, procedures with `EXEC`, and the views
with `SELECT ... FROM`. Function signatures below show types and defaults; example
blocks are separate batches to run after installation.
Prefer dedicated `test.assert_*` procedures for expectations, not plain comparison
results or manual `IF ... THROW` checks. See [all assertion examples](assertion-recipes.md).

For complete AAA examples and registration/cleanup recipes, see
[static tests](static-test-recipes.md), [data tests](data-test-recipes.md), and
[dimension tests](dimension-test-recipes.md).
For `object@action` checks over table business rules, see
[domain validation recipes](domain-validation-recipes.md).
For naming, private-helper grouping, suites, selectors and custom output, see
[discovery and runner recipes](runner-recipes.md).

On SQL Server, installation, registration, reset and test runs require `ROWCOUNT 0`.
If changed, issue `SET ROWCOUNT 0` directly in the calling batch beforehand.
Do not issue `SET ROWCOUNT` on Fabric Warehouse; it is unsupported.
Run the complete installer as one server batch, outside caller transactions and
with native implicit transactions OFF. Its nested compilation batches normalize
module SET options without changing caller settings.

All `assert_*` helpers are stored procedures: success returns without a result grid;
failure raises error 70001 with a `Unit-test fail:` marker. Value assertions delegate
to `is_*` functions returning bit 1/0. Legacy `fail` helpers still raise conversion
error 245. When upgrading, migrate custom scalar assertion calls to `EXEC`; the
installer replaces the old assertion functions and refreshes shipped tests.

## Table of contents

- [Assertions](#assertions)
  - [test.assert_equals](#testassert_equals): Compare scalar values or ordered JSON results.
  - [test.assert_not_equals](#testassert_not_equals):
    Require different values under the same equality rules.
  - [test.assert_like](#testassert_like): Require a SQL LIKE pattern match.
  - [test.assert_object_exists](#testassert_object_exists): Require a visible database object.
  - [test.assert_object_does_not_exist](#testassert_object_does_not_exist):
    Require absent object metadata.
  - [test.assert_empty_table](#testassert_empty_table):
    Require an existing user table or view with no rows.
  - [test.assert_equals_table](#testassert_equals_table):
    Compare matching columns and unordered rows, including duplicates.
  - [test.assert_float_equals](#testassert_float_equals):
    Compare FLOAT values with an absolute tolerance.
  - [test.assert_null](#testassert_null): Require SQL NULL.
  - [test.assert_not_null](#testassert_not_null): Require a non-NULL value.
  - [test.assert_error](#testassert_error):
    Check a caught error's number, message pattern and state.
  - [test.assert_resultset_equals](#testassert_resultset_equals):
    Execute and compare two ordered SELECT results.
  - [test.assert_schema_equals](#testassert_schema_equals):
    Compare two queries' column names, order and types.
  - [test.assert_signature](#testassert_signature):
    Compare a query with an explicit column/type signature.
- [Comparison predicates](#comparison-predicates)
  - [test.is_equal](#testis_equal): Return whether two values compare equal.
  - [test.is_equals](#testis_equals): Delegate to is_equal as a compatibility alias.
  - [test.is_float_equal](#testis_float_equal):
    Return whether FLOAT values are within an absolute tolerance.
  - [test.is_null](#testis_null): Return whether a value is NULL.
  - [test.is_not_null](#testis_not_null): Return whether a value is not NULL.
  - [test.is_json_equal](#testis_json_equal): Return whether shallow, ordered JSON values match.
- **Test definition and registration**
  - [test.vector](#testvector): Register one complete SQL argument list for a test case.
  - [test.dimension](#testdimension):
    Register one independent parameter domain for Cartesian test cases.
  - [test.set_registration_scope](#testset_registration_scope):
    Select global or session registration storage.
  - [test.clear_registrations](#testclear_registrations):
    Delete one test's vectors and dimensions from the selected store.
  - [test.clear_all_registrations](#testclear_all_registrations):
    Explicitly delete every registration in the selected store.
- **Failure and error helpers**
  - [test._fail](#test_fail): Internal scalar assertion-failure helper.
  - [test.fail](#testfail): Fail when an operation expected to throw succeeds.
  - [test.throw_error](#testthrow_error):
    Raise a low-level conversion error from a scalar expression.
  - [test.throw](#testthrow): Raise a configurable native error with optional procedure context.
- [Other APIs](#other-apis)
  - [test.format_message](#testformat_message): Replace up to four message placeholders.
  - [test.get_query_schema](#testget_query_schema):
    Return a SELECT's canonical column/type signature.
  - [test.run](#testrun): Discover, filter and execute tests.
  - [test.log](#testlog): Write a formatted log message.
  - [test.test](#testtest): Discover test procedures in the default tests schema.
  - [test.test_procedures](#testtest_procedures):
    Discover procedures and parsed naming metadata across all containers.


## API overview

**[Assertions](#assertions)**

| API | Type | Purpose |
| --- | --- | --- |
| [test.assert_equals](#testassert_equals) | Procedure | Compare scalar values or ordered JSON results. |
| [test.assert_not_equals](#testassert_not_equals) | Procedure | Require different values using the same equality rules. |
| [test.assert_like](#testassert_like) | Procedure | Require a SQL LIKE pattern match. |
| [test.assert_object_exists](#testassert_object_exists) | Procedure | Require a visible database object. |
| [test.assert_object_does_not_exist](#testassert_object_does_not_exist) | Procedure | Require that an object is absent from visible metadata. |
| [test.assert_empty_table](#testassert_empty_table) | Procedure | Require a table or view with no rows. |
| [test.assert_equals_table](#testassert_equals_table) | Procedure | Compare unordered table rows, including duplicate counts. |
| [test.assert_float_equals](#testassert_float_equals) | Procedure | Compare FLOAT values with an absolute tolerance. |
| [test.assert_null](#testassert_null) | Procedure | Require SQL NULL. |
| [test.assert_not_null](#testassert_not_null) | Procedure | Require a non-NULL value. |
| [test.assert_error](#testassert_error) | Procedure | Check caught error number, message pattern and state. |
| [test.assert_resultset_equals](#testassert_resultset_equals) | Procedure | Execute and compare two SELECT results. |
| [test.assert_schema_equals](#testassert_schema_equals) | Procedure | Two queries: compare their output column names, order and types. |
| [test.assert_signature](#testassert_signature) | Procedure | Signature + query: compare an explicit signature with the query's output schema. |

**[Comparison predicates](#comparison-predicates)**

| API | Type | Purpose |
| --- | --- | --- |
| [test.is_equal](#testis_equal) | Function | Return whether two values compare equal. |
| [test.is_equals](#testis_equals) | Function | Compatibility alias for is_equal; prefer is_equal in new code. |
| [test.is_float_equal](#testis_float_equal) | Function | Return whether FLOAT values are within an absolute tolerance. |
| [test.is_null](#testis_null) | Function | Return whether a value is NULL. |
| [test.is_not_null](#testis_not_null) | Function | Return whether a value is not NULL. |
| [test.is_json_equal](#testis_json_equal) | Function | Return whether shallow, ordered JSON values match. |

**Test definition and registration**

| API | Type | Purpose |
| --- | --- | --- |
| [test.vector](#testvector) | Procedure | Append one SQL argument list for a discovered test. |
| [test.dimension](#testdimension) | Procedure | Register a JSON array of values for one test parameter. |
| [test.set_registration_scope](#testset_registration_scope) | Procedure | Select global or session registration storage on this connection. |
| [test.clear_registrations](#testclear_registrations) | Procedure | Delete one test's vectors and dimensions from the selected store. |
| [test.clear_all_registrations](#testclear_all_registrations) | Procedure | Explicitly delete every registration in the selected store. |

**Failure and error helpers**

| API | Type | Purpose |
| --- | --- | --- |
| [test._fail](#test_fail) | Function | Internal scalar assertion-failure helper. |
| [test.fail](#testfail) | Procedure | Fail when an expected exception did not occur. |
| [test.throw_error](#testthrow_error) | Function | Raise a low-level error from a scalar function. |
| [test.throw](#testthrow) | Procedure | Raise error 70000 with optional procedure context. |

**[Other APIs](#other-apis)**

| API | Type | Purpose |
| --- | --- | --- |
| [test.format_message](#testformat_message) | Function | Replace up to four message placeholders. |
| [test.get_query_schema](#testget_query_schema) | Procedure | Return a SELECT's canonical column/type signature. |
| [test.run](#testrun) | Procedure | Discover, filter and execute tests. |
| [test.log](#testlog) | Procedure | Write a formatted log message. |
| [test.test](#testtest) | View | List test procedures and parsed naming metadata. |
| [test.test_procedures](#testtest_procedures) | View | Discover procedures across all containers. |

## Assertions

These enforce test expectations: a mismatch raises an error and fails the test.
For renamed APIs and named arguments, see the [migration table](../CHANGES.md#api-naming-cleanup).

### test.assert_equals

Compares values through `test.is_equal`: SQL text/NULL equality, a limited numeric
shortcut, then shallow JSON comparison. Two NULLs match. Text comparison follows
SQL collation and padding rules; this is not byte-exact or tolerance-based equality.

**Syntax**

```sql
EXEC test.assert_equals
    @message = ...,  -- nvarchar(max)
    @expected = ..., -- nvarchar(max)
    @actual = ...;   -- nvarchar(max)
```

**Example**

```sql
EXEC test.assert_equals N'Equal text', N'value', N'value';
DECLARE @actual int = 6 * 7;
EXEC test.assert_equals N'Equal integers', 42, @actual;
EXEC test.assert_equals N'Equal NULLs', NULL, NULL;
```

For FLOAT inputs, implicit text conversion can lose precision. Prefer
`test.assert_float_equals`, with zero tolerance when exact equality is required.
For decimal values, the numeric-string shortcut accepts only lossless conversions;
see [is_equal limits](#testis_equal) before choosing this assertion.

### test.assert_not_equals

The inverse of `assert_equals`, using the same `is_equal` rules. Equal values,
including two NULLs or numerically equivalent strings, fail. A single NULL and a
non-NULL value differ. This is not byte-exact inequality.

```sql
EXEC test.assert_not_equals N'Values must differ', 1, 2;
EXEC test.assert_not_equals N'NULL differs from a value', NULL, 1;
```

### test.assert_like

Accepts `@message`, `@expected_pattern` and `@actual`, all `nvarchar(max)`.
Uses SQL LIKE and its collation rules; `%`, `_` and bracket patterns are supported.
Two NULLs match; one NULL fails. Patterns exceeding 8000 bytes fail rather than
being truncated. Use `[%]`, `[_]` and `[[]` for literal wildcard characters.
Mismatch messages include both values' byte lengths and Unicode-safe head/tail
previews. Failure diagnostics limit caller context to 200 characters.

```sql
EXEC test.assert_like N'Expected prefix', N'Customer%', N'Customer 42';
EXEC test.assert_like N'Literal underscore', N'customer[_]id', N'customer_id';
```

There is no `test.assert_not_like`. Use a SQL predicate with an existing assertion:

- `CASE` converts `NOT LIKE` to a bit; ELSE 0 also rejects NULL.
- `test.assert_equals` requires the predicate to be true.

```sql
DECLARE @name nvarchar(100) = N'customer_id', @has_no_spaces bit;
SET @has_no_spaces = CASE WHEN @name NOT LIKE N'% %' THEN 1 ELSE 0 END;
EXEC test.assert_equals N'Name must not contain spaces', 1, @has_no_spaces;
```

### test.assert_object_exists

Accepts `@message nvarchar(max)` and `@object_name nvarchar(776)`. Checks
`OBJECT_ID`, so tables, views, procedures and other supported objects can be
checked. It does not check schemas, permissions or an object's type.
NULL/empty/missing names fail. Use a qualified name for persistent objects.

```sql
EXEC test.assert_object_exists N'Runner installed', N'test.run';
```

### test.assert_object_does_not_exist

Same arguments as `assert_object_exists`, but requires absent metadata.
NULL/empty names and names that PARSENAME cannot parse fail. Both object assertions can check a caller's temporary table
using `#name` or `[#name]`. Metadata visibility applies: an object hidden by
permissions can appear absent; this is not a permission assertion.

```sql
EXEC test.assert_object_does_not_exist N'Fixture removed', N'#customer_fixture';
```

### test.assert_empty_table

Accepts `@message nvarchar(max)` and `@table_name nvarchar(776)`. Checks for
any row with EXISTS, without reading or comparing individual values. A missing
table/view fails; an existing empty one passes.

```sql
EXEC test.assert_empty_table N'No rejected rows', N'dbo.rejected_rows';
```

### test.assert_equals_table

Accepts `@message nvarchar(max)`, `@expected_table nvarchar(776)` and
`@actual_table nvarchar(776)`. Requires matching visible column names, order and
base types (including lengths/precision/scale), then compares rows as a multiset.
Row order is ignored, but missing rows, changed values and different duplicate
counts fail. Two NULL values group together. Empty tables still need matching
columns. Nullability and collation metadata are not compared.

```sql
EXEC test.assert_equals_table N'Customer rows', N'#expected', N'#actual';
```

Both table assertions accept user tables and user-defined views in the current
database (one-part or schema-qualified names), and caller-created `#temp` tables
on SQL Server. Fabric requires persistent user tables/views: temporary inputs are
rejected before accessing unsupported tempdb metadata. Cross-database names,
system views, synonyms and SQL query strings are not accepted. The internal `get_table_info`
resolves visible objects and quotes catalog identifiers; assertions create no
objects and modify no input data. Query/permission errors propagate.

Equality groups every projected column with COUNT_BIG and compares both directions;
it does not use hashes or scalar FOR JSON. Character values use DATABASE_DEFAULT
collation and SQL padding rules, not byte equality. Non-Unicode text is converted
to Unicode first to preserve characters across code pages. Variable-length binary
values include their byte length, and datetimeoffset values include their offset:
an extra trailing zero byte or a different offset does not compare equal.
Character and fixed binary grouping keys use lossless MAX conversions to avoid
oversized fixed-width worktables. Other SQL engine grouping limits still apply.
Numeric, temporal, GUID,
binary and character columns are supported, including
MAX character/binary values. sql_variant, XML, text/ntext/image, rowversion, spatial and CLR
columns are rejected, even when empty. `assert_empty_table` has no column-type
restriction.

This is a tSQLt-style contract, not a drop-in API: T-TEST keeps the message first
and provides a mismatch summary, not a tSQLt row-difference grid.
Native SQL Server validation does not verify the Fabric data path.

### test.assert_float_equals

Delegates to `test.is_float_equal`, requiring an absolute difference no greater than `@tolerance`, including the boundary.
Tolerance must be non-NULL and non-negative; zero requires exact equality. Two NULLs
match, but one NULL fails.

**Syntax**

```sql
EXEC test.assert_float_equals
    @message = ...,   -- nvarchar(max)
    @expected = ...,  -- float
    @actual = ...,    -- float
    @tolerance = ...; -- float
```

**Example**

```sql
EXEC test.assert_float_equals N'Within tolerance', 1, 1.0625, 0.125;
EXEC test.assert_float_equals N'Exact FLOAT equality', 1.25, 1.25, 0;
```

### test.assert_null

Requires `test.is_null(@value) = 1`. Empty strings, empty binary values,
zero and JSON `[]` are not NULL. Convert non-binary inputs explicitly when needed.
A scalar subquery returning no rows evaluates to NULL.

**Syntax**

```sql
EXEC test.assert_null
    @message = ..., -- nvarchar(max)
    @value = ...;   -- varbinary(max)
```

**Example**

```sql
DECLARE @value nvarchar(128), @bytes varbinary(max);
SET @value = (SELECT name FROM sys.tables WHERE 1 = 0);
SET @bytes = CONVERT(varbinary(max), @value);
EXEC test.assert_null N'Empty scalar query returns NULL', @bytes;
```

### test.assert_not_null

Requires `test.is_not_null(@value) = 1`. Empty binary values are valid.
Convert other input types explicitly with `CONVERT(varbinary(max), @value)` when needed.

**Syntax**

```sql
EXEC test.assert_not_null
    @message = ..., -- nvarchar(max)
    @value = ...;   -- varbinary(max)
```

**Example**

```sql
EXEC test.assert_not_null N'Non-NULL bytes', 0x01;
EXEC test.assert_not_null N'Empty bytes are not NULL', 0x;
```

### test.assert_error

Checks `ERROR_NUMBER()`, `ERROR_MESSAGE()` and `ERROR_STATE()` inside CATCH.
NULL or DEFAULT skips an individual filter, but a genuine caught error is still
required. The message filter uses SQL LIKE, not literal equality, and must not
exceed 8,000 bytes (4,000 UTF-16 code units); larger filters raise assertion 70001.
Calls outside CATCH and the `fail` sentinel are rejected.
The sentinel is error 70001, state 1, with the exact message
`Unit-test fail: <<No error>>` or that exact prefix followed by `: ` and a custom
message. These message forms are reserved for `test.fail`; the marker elsewhere
inside another error is not a sentinel.

**Syntax**

```sql
EXEC test.assert_error
    @message = ...,                   -- nvarchar(max)
    @expected_number = NULL,           -- int
    @expected_message_pattern = NULL,  -- nvarchar(max)
    @expected_state = NULL;            -- int
```

**Example**

```sql
BEGIN TRY
    THROW 51024, N'Invalid customer: 42', 17;
END TRY
BEGIN CATCH
    EXEC test.assert_error N'Customer validation', 51024, N'%Invalid customer%', 17;
    EXEC test.assert_error N'Number-only check', @expected_number = 51024;
    EXEC test.assert_error N'Message-only check', @expected_message_pattern = N'%customer%';
END CATCH;
```

Optional filters can be omitted or supplied by name. Use `[%]`, `[_]` and `[[]`
to match literal LIKE wildcard characters. There is no `is_error` predicate.

### test.assert_resultset_equals

Executes two trusted SELECT strings separately, appends
`FOR JSON PATH, INCLUDE_NULL_VALUES`, then compares the results with
`test.is_json_equal` directly. It compares returned data, not SQL text, and emits no
result grid on success. Serialized JSON property names use exact identity, including case and
trailing spaces, without the scalar comparator's SQL text shortcut. Values retain
the JSON comparator's SQL collation rules at the top level; nested objects/arrays
(including dotted alias segments) are byte-exact raw JSON. Two empty captures compare as `[]`.
Native query errors propagate.
This compares serialized data, not SQL projection metadata: two dotted columns
can serialize identically to one JSON_QUERY column. Pair it with a schema assertion
when column count/names/types are part of the requirement.
Mismatch diagnostics budget previews and byte lengths for both results, including
long tails; they do not dump an unbounded expected result ahead of the actual one.

Use matching output column names and explicit ORDER BY clauses when order matters.
Inputs must be non-empty, single SELECT statements without CTEs, top-level set
operators or existing FOR JSON clauses; one trailing ASCII semicolon is accepted.
The delimiter may precede trailing comments; quoted text/identifiers and nested
block comments are preserved. Schema helpers also accept a leading delimiter after comments.
SQL-whitespace-only inputs, including control characters and Unicode spaces, are rejected.
Wrap UNION/EXCEPT/INTERSECT in a derived table. Dynamic SQL cannot access
caller local variables. This is not a read-only SQL validator.

The scalar `FOR JSON` capture is SQL Server-only; this API explicitly rejects
Fabric Warehouse because `FOR JSON` in subqueries is unsupported there.
Use `assert_equals_table` over persistent tables/views for Warehouse data comparisons,
and schema assertions when metadata must also match.

**Syntax**

```sql
EXEC test.assert_resultset_equals
    @message = ...,        -- nvarchar(max)
    @expected_query = ..., -- nvarchar(max)
    @actual_query = ...;   -- nvarchar(max)
```

**Example**

```sql
EXEC test.assert_resultset_equals
    @message = N'Table names must match',
    @expected_query = N'
        SELECT object_id, name FROM sys.objects
        WHERE type = N''U'' ORDER BY object_id',
    @actual_query = N'
        SELECT object_id, name FROM sys.tables ORDER BY object_id';
```

### test.assert_schema_equals

Renamed from `test.assert_query_schemas_equal`; argument names and behavior are
unchanged. Here, schema means the output columns, not a database schema such as `dbo`.

Compares column order, case-sensitive names and base SQL types, including lengths,
precision and scale. Returned values, row counts, nullability and collations are
not compared. Even empty results have a schema.

The shared metadata reader `test.get_query_schema` creates a uniquely named view in
`test`, reads its catalog metadata and drops it before comparison. SELECT rows
are not executed. No scalar `FOR JSON`, `INSERT EXEC` or result table is needed.
The caller needs `CREATE VIEW`, permission to alter the `test` schema, access
to the referenced objects, and permission to read `sys.sql_expression_dependencies`
(documented permissions: database `VIEW DEFINITION` and `SELECT` on that catalog view).

Supply trusted, single, view-compatible SELECT queries with unique named output
columns. CTEs and UNION are supported; leading/trailing semicolons and surrounding
whitespace are accepted. ORDER BY needs TOP or OFFSET, as in a view. Caller-local
variables, temporary tables and multiple-statement batches are not supported.
Schema-qualify referenced objects, for example `FROM dbo.Customer`, not
`FROM Customer`. The probe's `test` schema could otherwise bind a different object
than a caller's query. Unqualified object dependencies raise assertion error 70001;
CTE names and derived-table aliases do not require schema qualification.
Native query/permission errors propagate; a schema mismatch raises error 70001.
Cleanup failures do not replace the primary error. If an unrelated error leaves
a caller transaction uncommittable, roll it back to remove transactional probe DDL.

```sql
EXEC test.assert_schema_equals
    @message = N'Projection schema',
    @expected_query = N'SELECT CAST(1 AS int) AS id, CAST(NULL AS varchar(20)) AS name',
    @actual_query = N'SELECT CAST(99 AS int) AS id, CAST(''alpha'' AS varchar(20)) AS name';
```

### test.assert_signature

Renamed from `test.assert_schema_signature`; the expected signature is still
passed as `@expected_schema_signature`.

Uses the same metadata reader and restrictions as `assert_schema_equals`, but
accepts a canonical schema signature instead of an expected query. Format it as
`[column] type, [column] type`, using base SQL type names and no spaces inside
length/precision/scale parentheses. Column names and the signature are compared
exactly; `sysname` and alias types are described by their underlying SQL types.

```sql
EXEC test.assert_signature
    @message = N'Expected projection',
    @expected_schema_signature = N'[id] int, [name] varchar(20), [amount] decimal(18,2)',
    @actual_query = N'SELECT CAST(1 AS int) AS id, CAST(NULL AS varchar(20)) AS name,
                            CAST(10.50 AS decimal(18,2)) AS amount';
```

NULL, empty and whitespace-only queries/signatures fail assertions. Nonempty
signatures are not trimmed or normalized; canonical spacing and byte length remain
significant, including a trailing U+0000.
Schema-probe views
are cleaned on success and when query processing raises an error. These helpers
are schema assertions, not substitutes for result-data assertions.

## Comparison predicates

These return bit 1 or 0 without asserting. Use an assertion when a mismatch should
fail the test.

### test.is_equal

Returns bit 1 for equality or 0 for inequality without asserting. It first checks
SQL text/NULL equality, then tries `decimal(30,20)` equality for numeric strings
whose combined length is below 100. Otherwise, valid JSON is compared through
`test.is_json_equal`. Identical non-JSON strings can still compare equal.

The numeric shortcut is not arbitrary-precision equality. It permits only 10 integer
digits and rejects values with nonzero fractional digits beyond position 20 rather than
rounding them into false equality. Such values use text/JSON comparison instead; even
equivalent high-precision spellings can therefore compare unequal. This also applies to
`is_equals` and `assert_equals`. JSON numbers use the separate raw-value path below.

For exact decimal comparisons, choose a SQL decimal type covering your domain,
compare the typed values with `IS NOT DISTINCT FROM`, and assert the resulting bit.
Values beyond SQL's maximum decimal precision need a separate exact comparator;
FLOAT tolerance does not solve arbitrary-precision decimal equality.

**Syntax**

```sql
test.is_equal(
    @expected nvarchar(max),
    @actual nvarchar(max)
) RETURNS bit
```

**Example**

```sql
SELECT
    test.is_equal(N'001.50', N'1.5') AS numeric_equal, -- 1
    test.is_equal(NULL, NULL) AS null_equal,          -- 1
    test.is_equal(N'left', N'right') AS different;    -- 0
```

### test.is_equals

```sql
test.is_equals(@expected nvarchar(max), @actual nvarchar(max)) RETURNS bit
```

Compatibility alias for `test.is_equal`, preserving its NULL, numeric and JSON comparison
semantics. Prefer `test.is_equal` in new code; `test.assert_equals` calls it directly.

```sql
SELECT test.is_equals(NULL, NULL);       -- 1
SELECT test.is_equals(N'left', N'right'); -- 0
```

### test.is_float_equal

```sql
test.is_float_equal(@expected float, @actual float, @tolerance float) RETURNS bit
```

Returns 1 within the inclusive absolute tolerance, otherwise 0. Both NULL values
match only when tolerance is valid; one NULL does not match. Negative or NULL
tolerance returns 0, not an assertion error. Opposite-sign comparisons avoid
overflow when subtracting extreme FLOAT values. Same-sign comparisons check both
equivalent boundaries so rounded subtraction cannot admit an out-of-tolerance pair.

### test.is_null

```sql
test.is_null(@value varbinary(max)) RETURNS bit
```

Returns 1 for SQL NULL, otherwise 0. Empty binary/text values are not NULL.

### test.is_not_null

```sql
test.is_not_null(@value varbinary(max)) RETURNS bit
```

Returns 1 for a non-NULL value, otherwise 0.

### test.is_json_equal

Returns bit 1 when shallow JSON objects or ordered arrays match, otherwise 0.
Property order is ignored; row order, property names, JSON types and values matter.
Property keys use exact byte length and binary content, including trailing spaces
and U+0000. Top-level string values retain SQL collation and trailing-space comparison rules.
Numeric spellings are byte-exact: `1`/`1.0` and `1e0`/`1E0` differ. Nested objects/arrays are compared
as byte-exact raw JSON text, including nested keys, string case and property order;
they are not recursively normalized. Dotted query aliases become nested objects.

Both inputs must be valid JSON objects or both must be arrays. Invalid JSON, NULL
or an object/array mismatch returns 0. Intended result rows have unique column names
of at most 128 characters.

**Syntax**

```sql
test.is_json_equal(
    @expected nvarchar(max),
    @actual nvarchar(max)
) RETURNS bit
```

**Example**

```sql
SELECT
    test.is_json_equal(
        N'[{"id":1,"name":"A"}]', N'[{"name":"A","id":1}]') AS column_order, -- 1
    test.is_json_equal(N'[1,2]', N'[2,1]') AS row_order,                    -- 0
    test.is_json_equal(N'[1]', N'[1.0]') AS numeric_spelling;               -- 0
```

## Other APIs

Formatting, explicit failures, error helpers, execution, logging and discovery.

### test.get_query_schema

Returns a textual result-schema signature through `@schema_signature OUTPUT`; this is
not a database schema name. It uses the same metadata-only probing and permissions as
[`test.assert_schema_equals`](#testassert_schema_equals), without comparing results.

```sql
DECLARE @signature nvarchar(max);
EXEC test.get_query_schema
    @message = N'Read projection metadata', -- nvarchar(max)
    @query = N'SELECT 1 AS id',             -- nvarchar(max)
    @schema_signature = @signature OUTPUT; -- nvarchar(max), required OUTPUT
SELECT @signature; -- [id] int
```

### test.format_message

Replaces `%1` through `%4` sequentially and returns the formatted text. A NULL
parameter becomes `<null>`; DEFAULT leaves its placeholder unchanged. A NULL
message returns NULL. Each replacement is converted to at most 4,000 characters.
Convert dates and binary values to the desired text format explicitly. Tokens are
literal ASCII: fullwidth percent signs or digits are not substituted.

**Syntax**

```sql
test.format_message(
    @message nvarchar(max),
    @p1 sql_variant = N'[unassigned]',
    @p2 sql_variant = N'[unassigned]',
    @p3 sql_variant = N'[unassigned]',
    @p4 sql_variant = N'[unassigned]'
) RETURNS nvarchar(max)
```

**Example**

```sql
SELECT test.format_message(
    N'Customer %1: %2', 42, N'active', DEFAULT, DEFAULT);
-- Customer 42: active
```

### test._fail

Internal scalar helper, renamed from the former `test.fail` function. Prefer
assertion procedures in ordinary tests. Always raises an assertion failure with
the `Unit-test fail:` marker. Its declared
return type is int, but it does not return successfully. The runner classifies
this as an assertion failure rather than an unexpected exception.
On SQL Server, this classification also supports localized conversion-error messages.

**Syntax**

```sql
test._fail(@message nvarchar(max)) RETURNS int
```

**Example: intentionally fails**

```sql
SELECT test._fail(N'Expected a positive balance');
```

### test.fail

Always raises native error 70001 containing `Unit-test fail: <<No error>>`. Place it immediately after an
operation expected to throw, in the same TRY block. If the operation succeeds,
the sentinel prevents a false pass: error assertion helpers reject its marker.
This procedure never succeeds and has no scalar return value.
Renamed from `test.fail_no_error`. An optional `@message nvarchar(1000) = NULL`
adds diagnostic text after the marker; omitted, NULL and empty messages preserve
the original sentinel. Longer inputs are truncated to the parameter's 1,000
UTF-16 code-unit limit. The custom text is retained when `assert_error` rejects
the sentinel. It signals a missing expected error, not a general custom failure.

**Syntax**

```sql
EXEC test.fail;
EXEC test.fail @message = N'The operation should fail before this line';
```

**Example**

```sql
BEGIN TRY
    EXEC test.assert_equals N'Different values', N'left', N'right';
    EXEC test.fail N'The assertion should fail before this line';
END TRY
BEGIN CATCH
    EXEC test.assert_error N'Unequal values must fail', 70001,
        N'%Unit-test fail: Different values%', DEFAULT;
END CATCH;
```

### test.throw_error

Raises a low-level conversion error for a non-NULL message; NULL returns NULL.
Diagnostics are limited to the first 4,000 characters. Numeric or empty messages
are prefixed so they still cause an error. This helper does not add the assertion
marker; the internal `test._fail` function adds that assertion-failure marker.

**Syntax**

```sql
test.throw_error(@error_message nvarchar(max)) RETURNS nvarchar(max)
```

**Example: intentionally raises an error**

```sql
SELECT test.throw_error(N'Unexpected input');
```

### test.run

Runs discovered tests, prints progress, and returns per-test results and durations
grouped by tested-object schema. Assertion failures and unexpected exceptions are
reported separately; a failing run ultimately raises error 70000.

Run outside an explicit transaction. The runner does not automatically wrap each
test in a transaction; failed tests and callbacks roll back open transactions.
On SQL Server, implicit transactions must also be OFF; the runner rejects this mode without changing it.
Explicit-transaction rejection preserves pending caller writes, committability and
the caller's XACT_ABORT setting, including when caught by an outer TRY/CATCH.
See README for inherited session settings and Fabric-specific execution notes.

**Syntax**

```sql
EXEC test.run
    @test_names = NULL,         -- nvarchar(max), pipe-separated exact names/LIKE patterns
    @exclude_test_names = NULL, -- nvarchar(max), pipe-separated exact names/LIKE patterns
    @test_schemas = NULL,       -- nvarchar(max), comma-separated test-procedure schemas
    @exclude_test_schemas = NULL, -- nvarchar(max), excluded test-procedure schemas
    @max_failures = NULL,       -- int, defaults internally to 1000000
    @before_each_sql = NULL,    -- nvarchar(max), SQL executed before each case
    @log_proc_name = NULL,      -- nvarchar(256), defaults to test.log
    @tested_object_schemas = NULL, -- nvarchar(max), comma-separated tested-object schemas
    @exclude_tested_object_schemas = NULL, -- nvarchar(max), excluded tested-object schemas
    @after_each_sql = NULL,     -- nvarchar(max), cleanup after each attempted case
    @before_all_sql = NULL,     -- nvarchar(max), setup once for this run
    @after_all_sql = NULL,      -- nvarchar(max), cleanup once for this run
    @registration_scope = NULL; -- nvarchar(max), NULL inherits scope; explicit global/session overrides this run only
```

`@test_schemas` selects the schemas containing test procedures. With neither schemas nor
names, only `tests` runs. Explicit names/patterns can select procedures in other schemas without
an additional schema argument. Specified schemas and name patterns intersect. An empty
schema selection or unmatched include name/pattern raises an error rather than passing.
Excluded name patterns that match nothing are ignored.

`@tested_object_schemas` filters the parsed tested object's main schema. Its exclusion
counterpart is `@exclude_tested_object_schemas`. They occupy positions eight and nine,
preserving the first seven parameter positions. The three new hooks occupy positions
ten through twelve; the existing `@before_each_sql` remains at position six.
Position thirteen selects registration storage for this run without changing
SESSION_CONTEXT. NULL retains the connection's current scope; explicit values must
be exactly `global` or `session`. Warehouse accepts only `global`.

The former `@schemas`/`@exclude_schemas` names are now
`@test_schemas`/`@exclude_test_schemas` for container selection. For the original
tested-object filtering behavior, use the object-schema pair instead. The former
singular `@test_object_schema`/`@exclude_test_object_schema` names are now plural.
The intermediate plural names `@test_object_schemas`/`@exclude_test_object_schemas`
are now `@tested_object_schemas`/`@exclude_tested_object_schemas`.
Old names are not aliases; positional order, types and defaults are unchanged by renaming.

Exact procedure names take precedence over LIKE interpretation, preserving identifiers
containing `%`, `_` or brackets. Otherwise `%`, `_`, and bracket character classes follow
SQL LIKE semantics. A quoted schema prefix is literal: `[select_star].%` selects that
schema, not `selectXstar`. `%` matches any procedure name; `*` is not a wildcard.
Pipe-separated overlapping selectors preserve duplicate detection rather than silently
deduplicating calls. Use a positive failure limit. A custom logger must accept the named
arguments used by `test.log`.

Explicit schema/name selection considers every stored procedure in the matching container,
not only conventionally named tests. Use dedicated test schemas and constrained patterns;
an unrestricted `%` can also select application or framework procedures.

**Example**

```sql
EXEC test.run
    @test_names = N'[tests].[test.assert_equals]|[tests].[test.assert_float_equals]',
    @max_failures = 1;

EXEC test.run @test_schemas = N'select_star';
EXEC test.run @test_names = N'[select_star].%';
EXEC test.run @test_schemas = N'tests', @tested_object_schemas = N'sys';
```

To run every default-discovered test in `tests`, use `EXEC test.run;`.

Registered vectors replace the single argumentless invocation with one call per
stored row. Dimensions add their Cartesian product as independent named-argument
calls, after all selected tests' explicit vectors. Two vectors plus domains of two
and three values give eight calls. Duplicate vectors and values remain separate calls.
An unregistered procedure
still executes once. Registrations and reporting metadata are captured before all hooks.
Changing scope or registration rows in a hook affects later runs, not this run.

**Lifecycle hooks**

| Hook | Frequency |
| --- | --- |
| `@before_all_sql` | Once before the first case in this `test.run`. |
| `@before_each_sql` | Before every static, vector or dimension case. |
| `@after_each_sql` | After every attempted case, including failed or partially completed setup. |
| `@after_all_sql` | Once after this run, including early stops and failed suite setup. |

All hooks are optional trusted SQL batches, executed with `sys.sp_executesql`.
No automatic `SetUp`/`TearDown` discovery or tSQLt-style transaction isolation is provided.
Zero planned cases run no hooks. Preflight guards run before hooks: transaction and
scope checks, an explicitly requested container with no discovered procedures, and
registration snapshot/case-count validation. These failures run no hooks.
An unmatched include name/pattern is instead handled as an invalid static case
during execution; setup and cleanup hooks can run before error 50000.
Duplicate static names are also execution-time errors, not preflight guards.
Once execution starts, cleanup is attempted at most once at each level, including
after setup failures.
Case cleanup happens before moving to another case or stopping at the failure limit.
Suite cleanup happens before final reporting.

Setup and cleanup-only errors abort and retain their native error number/message.
An active primary error is rethrown after cleanup; a secondary cleanup error prints
a warning instead of masking it. A recorded failure in the current case (or run,
for suite cleanup) remains primary; failed case cleanup stops subsequent cases.
Hooks and failed bodies roll back open transactions on errors; successful hooks do
not receive automatic rollback. Create shared SQL Server #temp fixtures in the calling
batch, not inside a hook's dynamic batch. Use persistent user tables on Fabric.
With cleanup hooks, invalid/duplicate static test-name errors abort after cleanup.
Without cleanup hooks, their legacy RAISERROR behavior is preserved.

```sql
EXEC test.run @test_names = N'[tests].[test.assert_null]',
    @before_all_sql = N'PRINT ''Suite setup'';',
    @before_each_sql = N'PRINT ''Case setup'';',
    @after_each_sql = N'PRINT ''Case cleanup'';',
    @after_all_sql = N'PRINT ''Suite cleanup'';';
```

Vector calls log start/completion events with the full EXEC in `@data`. Detail-grid
columns stay unchanged; registered rows show the static-style name and unchanged
parameters in parentheses, for example `power@vectors (-2,3,-8)`. Exact EXEC text
remains in internal results and logger data, not in the displayed test name.
Mixed/vector summaries distinguish selected procedures, planned cases and attempted
cases. Errors stop at the existing failure limit after completion is logged.
Missing sources are skipped without consulting the other store; only a test with
neither source registered uses static execution. There is no fixed case cap.
BIGINT count overflow is rejected before callbacks. One procedure's product is
materialized at a time; large products can still exhaust memory or SQL text limits.

### test.set_registration_scope

Selects vector and dimension storage for subsequent calls on this connection. **Global is the
default:** no setter call is needed when the session-context key is unset.

```sql
EXEC test.set_registration_scope @scope = N'global';  -- shared [test].[test_vectors]
EXEC test.set_registration_scope @scope = N'session'; -- caller-created #test_vectors
```

The required `nvarchar(max)` argument accepts exactly `global` or `session`;
NULL, uppercase alternatives and padding are errors. The mutable session-context
key is `ttest:vectors:scope`. Global means permanent storage in the current database,
not `##` tables or a setting for other connections. The setter creates or clears
nothing. On pooled/reused SQL Server connections, explicitly choose the intended scope.
Fabric Warehouse (EngineEdition 11) always uses global scope and never reads session context.
`test.set_registration_scope N'global'` is a no-op there; `test.set_registration_scope N'session'` raises an error
because session scope for vectors and dimensions is unavailable.

### test.vector

Appends one complete, trusted SQL argument list. SQL handles argument binding,
defaults and conversions; the framework does not split or rewrite the text.

**Syntax**

```sql
EXEC test.vector
    @test_name = ...,     -- nvarchar(max), required
    @arguments_sql = ...; -- nvarchar(max), required
```

Use schema-qualified names of discovered tests in the current database; database/server
qualification is rejected. Accepted names are stored in canonical quoted form.
NULL or SQL-whitespace-only argument text (including controls and Unicode spaces)
is rejected. SQL literal text `NULL` and
`N''` are valid arguments. Use Unicode literals inside the argument list when needed.
The text is test code, not safe input from untrusted callers.
The SQL text and resolved test name must round-trip through UTF-8; invalid Unicode is rejected.

**Example: create and run a repeatable vector test**

Run the complete block after `install.sql` in a dedicated test database. It creates
the procedure before registering arguments, then clears only its own cases. Repeating
the block executes two cases without adding duplicates or clearing shipped POWER vectors.

```sql
CREATE OR ALTER PROC [tests].[abs@vector_example]
    @input int, @expected int
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @actual int;

    -- Arrange
    --N/A

    -- Act
    SET @actual = ABS(@input);

    -- Assert
    EXEC test.assert_equals N'ABS must return the expected magnitude', @expected, @actual;
END;
GO

EXEC test.set_registration_scope @scope = N'global';
EXEC test.clear_registrations @test_name = N'[tests].[abs@vector_example]';
EXEC test.vector
    @test_name = N'[tests].[abs@vector_example]',
    @arguments_sql = N'-7, 7';
EXEC test.vector
    @test_name = N'[tests].[abs@vector_example]',
    @arguments_sql = N'NULL, NULL';
EXEC test.run @test_names = N'[tests].[abs@vector_example]';
```

Installation creates the global table if absent, using the same ordinary DDL on both
platforms. Existing compatible tables and their saved rows are retained:

```sql
CREATE TABLE [test].[test_vectors] (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameters varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL
);
```

Installation also inserts the four standard `[tests].[power@vectors]` cases if missing,
without duplicating them on reinstall. The built-in POWER procedure and its vectors
are defined and deployed by `install.sql`, the authoritative framework source.

For session storage, create `#test_vectors` with the same columns directly in the
outer calling batch, then select `session`. Do not create it inside a setup procedure.
Compatible user-defined types/storage options are allowed; extra columns need defaults
or must permit NULL. Duplicate rows must be allowed. Storage APIs never provision
or drop tables; uninstallation preserves the global table and data. Global definitions
are shared and survive connection closure.

If the table is unavailable to `OBJECT_ID`, registration prints a warning and suggested
DDL, skips the call and returns before validating inputs. There is no scope fallback
or permission-diagnosis layer; the user fixes setup. Native INSERT errors propagate.
Serialize permanent edits during snapshot copying; concurrent read-only runs are supported.

### test.dimension

Registers one independent domain for a declared parameter. All arguments are
required `nvarchar(max)` values; parameter names include `@`.

Create the dimension table yourself, using this DDL for global storage or the
name `#test_dimension_values` directly in the calling batch for session storage:

```sql
CREATE TABLE [test].[test_dimension_values] (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameter_name varchar(512) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    value varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL
);

EXEC test.dimension N'[tests].[replicate@dimensions]', N'@number', N'[1,2]';
EXEC test.dimension
    @test_name = N'[tests].[replicate@dimensions]',
    @parameter_name = N'@text',
    @values_json = N'["a","bb","ccc"]';
EXEC test.run N'[tests].[replicate@dimensions]'; -- Six cases.
```

Use a nonempty JSON array of numbers, strings and null. Strings become quoted
Unicode literals, numbers keep their JSON spelling, and null becomes SQL `NULL`.
Booleans, objects and nested arrays are unsupported; use numeric 0/1 for bits.
SQL performs parameter conversion. Omitted parameters retain their SQL defaults.
Stored literals (after escaping) and generated argument lists have a shared
16 MiB UTF-8 limit for Warehouse compatibility. NUL and invalid Unicode strings
are rejected rather than silently changed. These errors use the atomic INSERT's
native NOT NULL error.
Names resolve through test discovery and parameter metadata; unknown names fail.
Resolved test names must also round-trip through UTF-8.
Repeating a domain is an error, not an append or replacement. Reset the selected
store before redefining it. Duplicate array elements are retained.

An unavailable table warns and skips registration, with suggested DDL, just like
`test.vector`. Native INSERT errors propagate without leaving a partial domain.
Installation verifies `replicate@dimensions` through an owned wrapper with global
domains on both engines, then removes only the wrapper and its registrations.
Saved domains, including extra metadata, are not deleted. The dimension table is
dropped only if verification created it.

The runner materializes each procedure's dimension product before executing its
cases. Keep domains small: BIGINT overflow checks are not a resource budget, and
`@max_failures` does not cap generation or the number of planned combinations.
Explicit vectors add cases to the product; they do not multiply it.

### test.clear_registrations

Deletes one test's vector and dimension rows, retaining scope and tables.
The `@test_name nvarchar(max)` argument is required:
this example uses the procedure created in the [vector example](#testvector).

```sql
EXEC test.clear_registrations @test_name = N'[tests].[abs@vector_example]';
```

The name must resolve to a schema-qualified discovered test in this database, as for
registration. Invalid names or NULL raise error 70000 before deleting anything.
Omitting the argument raises native error 201. Other tests' registrations are preserved.
An unavailable table is silently skipped. Native DELETE errors propagate; the two
deletes are not an atomic pair. Global rows for this name remain shared by all users.

### test.clear_all_registrations

Explicitly deletes every vector and dimension row in the selected store, without
dropping tables or changing scope. This maintenance procedure has no parameters:

```sql
EXEC test.clear_all_registrations;
```

In global scope this deletes definitions shared by all users, including the shipped
POWER cases; reinstallation restores missing defaults. Do not use it in sample
runners or shared setup where a targeted reset suffices. Missing tables are silently
skipped; native DELETE errors propagate and the two deletes are not an atomic pair.

### test.log

Writes a formatted message using severity-0 RAISERROR WITH NOWAIT. Severity is a
text label, not a SQL error level; logging an `error` does not fail a test.
Optional procedure and row-count context is appended. Data that exceeds the inline
budget or contains a carriage return is printed separately in chunks. The header is
limited to 2,044 UTF-16 units including its metadata tail; data chunks contain
at most 4,000 units. Truncation/chunking does not split a surrogate pair.
Data chunks retain trailing spaces. These output contracts are checked by
`tests\regression\logger-tests.ps1`, not just by SQL smoke tests.

**Syntax**

```sql
EXEC test.log
    @message = NULL,           -- nvarchar(max)
    @data = NULL,              -- nvarchar(max)
    @severity = N'debug',      -- nvarchar(8): debug, info, warning, error
    @p1 = N'!unassigned',      -- sql_variant
    @p2 = N'!unassigned',      -- sql_variant
    @p3 = N'!unassigned',      -- sql_variant
    @p4 = N'!unassigned',      -- sql_variant
    @p1_str = N'!unassigned',  -- nvarchar(max)
    @p2_str = N'!unassigned',  -- nvarchar(max)
    @p3_str = N'!unassigned',  -- nvarchar(max)
    @p4_str = N'!unassigned',  -- nvarchar(max)
    @proc_id = NULL,          -- int
    @rowcount = NULL;         -- int
```

Use `%1` through `%4` placeholders. The corresponding `@pN_str` is used when
`@pN` is unassigned; replacements still have a 4,000-character limit. Use `@data`
for longer text.
If both arguments are unassigned, `%N` stays literal instead of exposing the
internal marker. Explicit NULL becomes `<null>`; an assigned `@pN` takes precedence.
Only the exact reserved marker is unassigned: different case, trailing spaces or
extra characters are explicit values. `test.format_message` likewise recognizes
only its exact `[unassigned]` marker.
Marker identity is converted text length/bytes, independent of `sql_variant`
collation metadata.
The formatter's `[unassigned]` string is an ordinary assigned value in `test.log`.
Only literal ASCII `%1` through `%4` are tokens; fullwidth lookalikes stay literal.

**Example**

```sql
EXEC test.log
    @message = N'Processed %1 rows for %2',
    @p1 = 42,
    @p2 = N'customers',
    @severity = N'info',
    @rowcount = 42;
```

### test.throw

Raises error 70000 with state 1 by default. An optional procedure object ID appends
`<Procedure:> [schema].[procedure]` to the message. This is an exception, not the
assertion-failure marker produced by `test._fail`. Assertions reuse this procedure
with `@error_number = 70001` and the `Unit-test fail:` prefix.

**Syntax**

```sql
EXEC test.throw
    @message = ...,        -- nvarchar(max), required
    @proc_id = NULL,       -- int
    @error_number = 70000; -- int
```

**Example: intentionally raises an error**

```sql
EXEC test.throw @message = N'Invalid test setup';
```

### test.test

Default discovery view over every procedure in the `tests` schema. It parses names such as
`[tests].[dbo.Customer@insert]` into tested object `[dbo].[Customer]` and action
`insert`. Conceptual tests can use `object@action` without an object schema.

For physical targets, `@action` is optional: `[tests].[dbo.Customer]` has target
`[dbo].[Customer]` and NULL `tested_action`. Conceptual names require nonempty object
and action parts under the bundled naming validator; their target schema/full name
are NULL. The first `@` separates object from action; later dots or `@` belong to
the action. The validator checks physical-object existence separately, not as an
automatic precheck for every targeted `test.run`.

**Syntax**

```sql
SELECT
    test_proc_full_name,
    tested_object_full_name,
    tested_object_schema_name,
    tested_object_name,
    tested_action,
    test_proc_name,
    tested_object_main_schema_name
FROM test.test;
```

**Example**

```sql
SELECT test_proc_full_name, tested_object_full_name, tested_action
FROM test.test
ORDER BY test_proc_full_name;
```

### test.test_procedures

Schema-neutral discovery used by the runner and registration APIs. It exposes the same
parsed columns as `test.test`, plus `test_proc_schema_name` and `test_proc_id`, for all
visible stored procedures. Discovery alone does not classify an application procedure as
a test: default execution still selects only `tests`; other containers require an explicit
schema or name/pattern selection. Only select schemas that contain test procedures.
Only literal ASCII `.` and `@` delimiters split names; fullwidth lookalikes are
identifier characters. Registered full names preserve catalog spelling, even when
SQL identifier resolution is case-insensitive.

`tested_object_main_schema_name` normally equals `tested_object_schema_name`.
For the literal target schema `private`, it instead uses
`PARSENAME(tested_object_name, 2)`. For example,
`[tests].[private.dbo.NormalizeEmail@valid]` has physical target
`[private].[dbo.NormalizeEmail]`, target schema `private`, target name
`dbo.NormalizeEmail`, and main schema `dbo`. Without a parseable owner prefix, the
main schema is NULL. The runner's tested-object schema filters and report grouping
use this main schema; container selection still uses `test_proc_schema_name`.
See [private-helper grouping](runner-recipes.md#group-private-helpers-by-their-owner-schema).
