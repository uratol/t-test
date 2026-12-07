# Assertion recipes

**Use a dedicated `test.assert_*` procedure whenever one fits the requirement.**
An assertion fails the test; a plain comparison or `test.is_*` result does not.
Do not replace `assert_null`, `assert_like`, or table assertions with manual
`IF ... THROW` checks or `assert_equals` over comparison bits.

These short examples show all fourteen assertions. They are direct assertion calls,
not installed test procedures; use [static recipes](static-test-recipes.md) to put
them in Arrange / Act / Assert tests. Compute actual values in Act and call the
assertions in Assert. Keep independent expectations, not copies of the implementation.

Run `install.sql` first in a dedicated SQL Server 2022+ or Fabric Warehouse database.
Run each example as a separate batch. The result-query example is SQL Server-only;
schema examples require view-creation permissions. Native checks do not prove Fabric
execution. See the [API reference](api.md#assertions) for full contracts and limits.

## Choose the assertion

| Requirement | Assertion and example |
| --- | --- |
| Scalar values match | [`test.assert_equals`](#values-patterns-and-float) |
| Values differ | [`test.assert_not_equals`](#values-patterns-and-float) |
| SQL LIKE pattern matches | [`test.assert_like`](#values-patterns-and-float) |
| FLOAT is within absolute tolerance | [`test.assert_float_equals`](#values-patterns-and-float) |
| Value is SQL NULL | [`test.assert_null`](#null-and-non-null) |
| Value is not SQL NULL | [`test.assert_not_null`](#null-and-non-null) |
| Expected error occurred | [`test.assert_error`](#expected-error) |
| Object exists | [`test.assert_object_exists`](#objects-empty-tables-and-table-data) |
| Object does not exist | [`test.assert_object_does_not_exist`](#objects-empty-tables-and-table-data) |
| Table/view is empty | [`test.assert_empty_table`](#objects-empty-tables-and-table-data) |
| Tables have matching columns and unordered rows | [`test.assert_equals_table`](#objects-empty-tables-and-table-data) |
| SELECT result data matches | [`test.assert_resultset_equals`](#query-data-sql-server-only) |
| SELECT column schemas match | [`test.assert_query_schemas_equal`](#query-schema) |
| SELECT has an independently specified schema | [`test.assert_schema_signature`](#query-schema) |

## Values, patterns, and FLOAT

Use LIKE for SQL patterns, not regex. For regex, see
[domain validation](domain-validation-recipes.md#recipe-1-email-format).

- `assert_equals` and `assert_not_equals` compare scalar values under the API's
  equality rules; `assert_like` checks `%`, `_`, and bracket patterns.
- `assert_float_equals` takes an explicit absolute tolerance; do not use text
  equality for FLOAT precision.

```sql
DECLARE @actual int = ABS(-7);
EXEC test.assert_equals N'ABS(-7) must be 7', 7, @actual;
EXEC test.assert_not_equals N'Magnitude must not be zero', 0, @actual;
EXEC test.assert_like N'Customer prefix', N'Customer%', N'Customer 42';
EXEC test.assert_float_equals N'Within tolerance', 1, 1.0625, 0.125;
```

## NULL and non-NULL

The value argument is `varbinary(max)`. Convert other types explicitly into a
variable before calling these procedures.

- `assert_null` requires SQL NULL, not zero or empty text.
- `assert_not_null` accepts empty bytes: emptiness and NULL are different contracts.

```sql
DECLARE @value int = NULL, @bytes varbinary(max);
SET @bytes = CONVERT(varbinary(max), @value);
EXEC test.assert_null N'Missing value must be NULL', @bytes;
EXEC test.assert_not_null N'Empty bytes are still present', 0x;
```

## Expected error

Assert the error inside CATCH, not by comparing `ERROR_NUMBER()` manually.

- `test.fail_no_error` prevents a false pass if conversion unexpectedly succeeds.
- `assert_error` checks the caught number; it rejects the missing-error sentinel.

```sql
DECLARE @input nvarchar(30) = N'not-an-int', @actual int;
BEGIN TRY
    SET @actual = CONVERT(int, @input);
    EXEC test.fail_no_error;
END TRY
BEGIN CATCH
    EXEC test.assert_error N'Invalid integer conversion', @expected_number = 245;
END CATCH;
```

## Objects, empty tables, and table data

This complete fixture example creates only two named tables in the dedicated demo
database. Persistent tables work with both platform APIs; Fabric table assertions
do not accept `#temp` inputs. IF statements below guard ownership and cleanup only,
not test expectations.

- `assert_object_exists`/`assert_object_does_not_exist` verify metadata presence;
  `assert_empty_table` checks the actual table before loading rows.
- `assert_equals_table` compares columns and duplicate-aware rows without requiring
  the same order. Cleanup removes only tables successfully created by this block.

```sql
IF OBJECT_ID(N'tests.assert_recipe_expected') IS NOT NULL
    OR OBJECT_ID(N'tests.assert_recipe_actual') IS NOT NULL
    THROW 51090, 'Use unused fixture names in a disposable database.', 1;

DECLARE @expected_created bit = 0, @actual_created bit = 0;
BEGIN TRY
    CREATE TABLE tests.assert_recipe_expected (id int);
    SET @expected_created = 1;
    CREATE TABLE tests.assert_recipe_actual (id int);
    SET @actual_created = 1;
    INSERT tests.assert_recipe_expected VALUES (1), (1), (2);

    EXEC test.assert_object_exists N'Actual fixture exists', N'tests.assert_recipe_actual';
    EXEC test.assert_empty_table N'Actual fixture starts empty', N'tests.assert_recipe_actual';

    INSERT tests.assert_recipe_actual VALUES (2), (1), (1);
    EXEC test.assert_equals_table N'Rows and duplicate counts match',
        N'tests.assert_recipe_expected', N'tests.assert_recipe_actual';

    DROP TABLE tests.assert_recipe_actual;
    SET @actual_created = 0;
    EXEC test.assert_object_does_not_exist N'Actual fixture removed',
        N'tests.assert_recipe_actual';
    DROP TABLE tests.assert_recipe_expected;
END TRY
BEGIN CATCH
    IF @actual_created = 1 DROP TABLE IF EXISTS tests.assert_recipe_actual;
    IF @expected_created = 1 DROP TABLE IF EXISTS tests.assert_recipe_expected;
    THROW;
END CATCH;
```

## Query schema

Schema assertions check ordered column names/types, not values, row counts,
nullability, or collation. Never use them as substitutes for required data checks.
Schema-qualify object references, such as `FROM dbo.Customer`: unqualified objects
are rejected to prevent binding in the probe's `test` schema.

- `assert_schema_signature` checks an independently written schema contract.
- `assert_query_schemas_equal` compares two projections; different data can still
  have matching schemas.

```sql
EXEC test.assert_schema_signature N'Integer identifier',
    N'[id] int', N'SELECT CAST(1 AS int) AS id';
EXEC test.assert_query_schemas_equal N'Matching projections',
    N'SELECT CAST(0 AS int) AS id', N'SELECT CAST(99 AS int) AS id';
```

## Query data: SQL Server only

This helper uses SQL Server scalar `FOR JSON` capture and explicitly rejects Warehouse.
Use the table example for stored-table comparison; do not replace a data assertion
with schema equality. Add explicit ORDER BY when result order matters.

- `assert_resultset_equals` executes both SELECTs and compares returned data.
- The expected value is the literal 7, not a second ABS call.

```sql
EXEC test.assert_resultset_equals N'ABS result data',
    N'SELECT CAST(7 AS int) AS magnitude',
    N'SELECT ABS(-7) AS magnitude';
```

Serialized JSON keys must match exactly, even in a case-insensitive database.
This is not SQL projection identity: dotted columns and a JSON_QUERY object can
produce the same JSON. Add `assert_query_schemas_equal` when column count/names/types
must match, or `assert_schema_signature` for an independent expected schema.

- `assert_resultset_equals` rejects `id` versus `ID`; scalar text equality is not used.
- `fail_no_error` rejects a missing exception, and `assert_error` verifies the mismatch.

```sql
BEGIN TRY
    EXEC test.assert_resultset_equals N'Output aliases',
        N'SELECT 1 AS id', N'SELECT 1 AS ID';
    EXEC test.fail_no_error;
END TRY
BEGIN CATCH
    EXEC test.assert_error N'Case-only aliases must fail',
        70001, N'%Unit-test fail: Output aliases%', 1;
END CATCH;
```

## When no dedicated assertion exists

There is no `test.assert_not_like` or regex assertion. For such predicates, compute
a bit or violation count and use `assert_equals`. This fallback is not preferred
when `assert_like`, `assert_null`, or another dedicated assertion fits.
Predicates may also be used as actual values when the predicate itself is under test.

- `CASE` maps a true NOT LIKE condition to 1; false or NULL produces 0.
- `assert_equals` requires the condition to hold, so a NULL input fails this rule.

```sql
DECLARE @name nvarchar(100) = N'customer_id', @has_no_spaces bit;
SET @has_no_spaces = CASE WHEN @name NOT LIKE N'% %' THEN 1 ELSE 0 END;
EXEC test.assert_equals N'Name must not contain spaces', 1, @has_no_spaces;
```
