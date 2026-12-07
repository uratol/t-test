# Discovery and runner recipes

Group tests, combine selectors, replace the logger, and run saved cases through
existing naming conventions and public APIs.

Install `install.sql` first. Examples are independent: application test schemas,
the mixed-case recipe, and a custom logger require the setup stated in their sections.
Use a dedicated test database; SQL Server checks do not prove Fabric execution.

## Table of contents

- [Name a physical or conceptual test](#name-a-physical-or-conceptual-test)
- [Group private helpers by their owner schema](#group-private-helpers-by-their-owner-schema)
- [Use a schema as a test suite](#use-a-schema-as-a-test-suite)
- [Select, exclude, and stop early](#select-exclude-and-stop-early)
- [Replace the logger](#replace-the-logger)
- [Add vectors to dimension combinations](#add-vectors-to-dimension-combinations)
- [Choose global or session registrations](#choose-global-or-session-registrations)
- [Own a fixture with setup and cleanup hooks](#own-a-fixture-with-setup-and-cleanup-hooks)

## Name a physical or conceptual test

The procedure's schema is its container; its name encodes the target and optional
action. Brackets keep literal dots and `@` inside the name.

| Test procedure | Target object | Action |
| --- | --- | --- |
| `[tests].[dbo.DimCustomer]` | `[dbo].[DimCustomer]` | NULL |
| `[tests].[dbo.DimCustomer@email_is_valid]` | `[dbo].[DimCustomer]` | `email_is_valid` |
| `[tests].[email@valid_format]` | No physical target; concept `email` | `valid_format` |

The naming validator requires physical targets to exist. Conceptual names require
both `object` and `action`, with NULL target-schema metadata; bare `email` is invalid.

The first `@` separates object from action. Later dots or `@` remain part of the
action label, not nested suites or parameter bindings. Names do not generate logic,
and the validator is not an automatic precheck for every targeted run.

See [domain validation](domain-validation-recipes.md) for complete table-rule tests.

## Group private helpers by their owner schema

Targets in the literal schema `private` have special main-schema grouping:

| Test procedure | Physical target | Main schema for filtering/reporting |
| --- | --- | --- |
| `[tests].[private.dbo.NormalizeEmail@valid]` | `[private].[dbo.NormalizeEmail]` | `dbo` |

`dbo.NormalizeEmail` is one object name inside `private`; the helper must exist
when running the naming validator. Discovery derives the main schema using
`PARSENAME(tested_object_name, 2)`; the physical schema stays `private`.
Without a parseable owner prefix, the main schema is NULL. This is grouping, not
access control or isolation.

The following call assumes that helper test is installed:

- `@test_schemas` selects the procedure container, here `tests`.
- `@tested_object_schemas` selects the main schema: `dbo` includes this private helper;
  selecting `private` would not include it.

```sql
EXEC test.run
    @test_names = N'[tests].[private.dbo.NormalizeEmail@valid]',
    @test_schemas = N'tests',
    @tested_object_schemas = N'dbo';
```

`test.test_procedures` discovers all visible procedure schemas; `test.test` exposes
only `tests`. See the [discovery API](api.md#testtest_procedures).

## Use a schema as a test suite

Use dedicated schemas such as `customer_tests` and `order_tests`, with their test
procedures already installed. No suite registry or suite procedure is needed.

- `@test_schemas` accepts comma-separated container names.
- An unfiltered `test.run` selects only `tests`; explicit containers select their
  procedures even when those containers are not named `tests`.

```sql
EXEC test.run @test_schemas = N'customer_tests';
EXEC test.run @test_schemas = N'customer_tests,order_tests';
```

Every procedure in an explicitly selected schema is eligible. Keep application
procedures and logger helpers outside test suites.

## Select, exclude, and stop early

These examples use tests included in `install.sql`; they require no application fixture.

- `@test_names` accepts exact names or SQL LIKE patterns separated by `|`;
  `@exclude_test_names` removes matches from the selected set.
- `@max_failures = 1` stops after the first failed case; it does not limit dimension
  generation. Cleanup hooks are still attempted before stopping.

```sql
EXEC test.run
    @test_names = N'[tests].[test.assert_equals]|[tests].[test.assert_null]',
    @max_failures = 1;

EXEC test.run
    @test_schemas = N'tests',
    @test_names = N'[tests].test.assert%',
    @exclude_test_names = N'[tests].[test.assert_error]';
```

Exact names win over LIKE interpretation, including names containing `%`, `_`, or
brackets. Otherwise SQL LIKE applies: `%` is a wildcard, `*` is not. A quoted
schema prefix such as `[customer_tests].%` is literal. Names and containers intersect;
overlapping include selectors retain duplicate detection rather than deduplicating.

An unmatched include name/pattern or a container selection with no discovered
procedures raises an error; an unmatched exclusion is ignored. An unrestricted `%`
can select framework or application procedures outside `tests`, so constrain it
to a dedicated container.
See [test.run](api.md#testrun) for all selectors.

## Replace the logger

Pass an existing logger through `@log_proc_name`. This complete example installs
`[test_output].[log]` outside test containers and forwards to the default logger.
Use a dedicated demo database; review any existing logger before replacing it.

- The forwarding procedure preserves the full `test.log` signature and defaults,
  including `%1` through `%4`, their values and the long `@data` payload.
- `@log_proc_name` routes registered POWER cases through this logger; their
  start/completion events include full EXEC text and PASS, FAILED, or ERROR.

```sql
IF SCHEMA_ID(N'test_output') IS NULL
    EXEC(N'CREATE SCHEMA test_output AUTHORIZATION dbo;');
GO
CREATE OR ALTER PROCEDURE test_output.log
    @message nvarchar(max) = NULL,
    @data nvarchar(max) = NULL,
    @severity nvarchar(8) = N'debug',
    @p1 sql_variant = N'!unassigned',
    @p2 sql_variant = N'!unassigned',
    @p3 sql_variant = N'!unassigned',
    @p4 sql_variant = N'!unassigned',
    @p1_str nvarchar(max) = N'!unassigned',
    @p2_str nvarchar(max) = N'!unassigned',
    @p3_str nvarchar(max) = N'!unassigned',
    @p4_str nvarchar(max) = N'!unassigned',
    @proc_id int = NULL,
    @rowcount int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    EXEC test.log @message = @message, @data = @data, @severity = @severity,
        @p1 = @p1, @p2 = @p2, @p3 = @p3, @p4 = @p4,
        @p1_str = @p1_str, @p2_str = @p2_str, @p3_str = @p3_str, @p4_str = @p4_str,
        @proc_id = @proc_id, @rowcount = @rowcount;
END;
GO
EXEC test.set_registration_scope N'global';
EXEC test.run
    @test_names = N'[tests].[power@vectors]',
    @log_proc_name = N'[test_output].[log]';

EXEC test.run
    @test_names = N'[tests].[test.assert_null]',
    @log_proc_name = N'[test_output].[log]';
```

With standard registrations, expect four POWER PASS cases with start/completion
events, then one static PASS. Start/completion logger events are emitted only for
registered vectors and dimension cases. Static tests print progress/PASS directly
and send failure/summary messages to the logger, not those paired events.
This block does not reset or modify saved registrations. The forwarding logger
remains installed; keep it outside schemas passed to `@test_schemas`.
Logging severity `error` does not fail a test, but a throwing logger can abort the run.
Do not send sensitive argument values to shared logs.

## Add vectors to dimension combinations

First run the setup and Recipe 1 from
[dimension recipes](dimension-test-recipes.md#recipe-1-replicate-across-counts-and-tokens).
That creates the test and global domain store. Replace only this recipe's
registrations in the dedicated demo database; coordinate edits with other users.

- `test.clear_registrations` clears this test's vectors and domains; the two
  `test.vector` calls add complete cases already covered by its independent lookup.
- `test.dimension` defines 3 x 2 combinations. Vectors add two calls, producing
  **eight PASS cases**, not twelve. These two repeated combinations are intentional.

```sql
EXEC test.set_registration_scope @scope = N'global';
EXEC test.clear_registrations @test_name = N'[tests].[replicate@recipe_dimension_tokens]';
EXEC test.vector N'[tests].[replicate@recipe_dimension_tokens]', N'0, N''a''';
EXEC test.vector N'[tests].[replicate@recipe_dimension_tokens]', N'3, N''bc''';
EXEC test.dimension N'[tests].[replicate@recipe_dimension_tokens]', N'@count', N'[0,1,3]';
EXEC test.dimension N'[tests].[replicate@recipe_dimension_tokens]', N'@token', N'["a","bc"]';
EXEC test.run @test_names = N'[tests].[replicate@recipe_dimension_tokens]';
```

Registrations are captured before hooks. Register/reset before `test.run`; hook
changes affect later runs, not the current one.
Do not turn paired inputs and expected outputs into independent dimensions.

## Choose global or session registrations

| Scope | Storage and lifetime | Platform |
| --- | --- | --- |
| `global` | Permanent tables in this database; shared and retained after disconnect | SQL Server and Fabric Warehouse |
| `session` | Caller-created `#test_vectors` and, if needed, `#test_dimension_values`; local to the connection | SQL Server only |

The setter creates, clears, and copies nothing. Create session stores in the outer
calling batch using the [vector](api.md#testvector) and [dimension](api.md#testdimension)
column definitions, not inside a procedure or hook. Missing session stores do not
fall back to global cases.

Run this complete SQL Server-only example in one fresh connection to a dedicated
test database. It refuses existing caller stores or a procedure with the demo name.
Expected: **five PASS cases** (two vectors plus three one-parameter domain cases).
The expected values are a literal lookup, not a second call to `ABS`.
The guard and all mutations stay in one server batch, even for clients that
continue after errors; nested compilation creates the procedure.

- Create both temporary stores in the outer calling batch; `test.vector` and
  `test.dimension` register only this connection's cases.
- Success and failure paths restore `global` and remove only the demo's procedure
  and stores. Global registrations, including shipped POWER cases, are unchanged.

```sql
IF OBJECT_ID(N'tempdb..#test_vectors') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#test_dimension_values') IS NOT NULL
    OR OBJECT_ID(N'[tests].[abs@recipe_session]') IS NOT NULL
    THROW 51090, 'Use a fresh connection and unused session demo name.', 1;
DECLARE @procedure_owned bit = 0, @vectors_owned bit = 0, @dimensions_owned bit = 0;
BEGIN TRY
EXEC(N'CREATE PROCEDURE [tests].[abs@recipe_session] @input int
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @expected int, @actual int;

    -- Arrange
    SET @expected = CASE @input WHEN -7 THEN 7 WHEN 0 THEN 0 WHEN 9 THEN 9 END;

    -- Act
    SET @actual = ABS(@input);

    -- Assert
    EXEC test.assert_equals N''ABS must match the independent lookup'', @expected, @actual;
END;');
    SET @procedure_owned = 1;
    CREATE TABLE #test_vectors (
        procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
        parameters varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL
    );
    SET @vectors_owned = 1;
    CREATE TABLE #test_dimension_values (
        procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
        parameter_name varchar(512) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
        value varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL
    );
    SET @dimensions_owned = 1;
    EXEC test.set_registration_scope @scope = N'session';
    EXEC test.vector N'[tests].[abs@recipe_session]', N'-7';
    EXEC test.vector N'[tests].[abs@recipe_session]', N'9';
    EXEC test.dimension N'[tests].[abs@recipe_session]', N'@input', N'[-7,0,9]';
    EXEC test.run @test_names = N'[tests].[abs@recipe_session]';
END TRY
BEGIN CATCH
    EXEC test.set_registration_scope @scope = N'global';
    IF @vectors_owned = 1 DROP TABLE #test_vectors;
    IF @dimensions_owned = 1 DROP TABLE #test_dimension_values;
    IF @procedure_owned = 1 DROP PROCEDURE [tests].[abs@recipe_session];
    THROW;
END CATCH;
EXEC test.set_registration_scope @scope = N'global';
DROP TABLE #test_vectors, #test_dimension_values;
DROP PROCEDURE [tests].[abs@recipe_session];
```

Fabric Warehouse uses global storage and rejects session selection.

## Own a fixture with setup and cleanup hooks

This complete example owns a new `runner_fixture` schema and one static procedure
in a dedicated demo database. It uses a persistent fixture table on both SQL Server
and Fabric Warehouse; it does not depend on dynamic-hook #temp visibility.
Expected: one PASS, then a deliberately failed partial setup whose cleanup empties
the table. All demo objects are removed before returning.
The single guarded batch tracks ownership before cleanup. Its uppercase check
uses exact bytes, not the database's potentially case-insensitive text equality.

- `before_each` inserts the case input; `after_each` deletes it even when setup
  raises an error. Suite hooks assert that no fixture rows leak between runs.
- The outer owner drops its procedure, table and schema on success or failure.
  This is explicit cleanup, not automatic transaction rollback or hidden SetUp.

```sql
IF SCHEMA_ID(N'runner_fixture') IS NOT NULL
    OR OBJECT_ID(N'[tests].[fixture@recipe_hooks]') IS NOT NULL
    THROW 51090, 'Use unused fixture schema and procedure names.', 1;
DECLARE @schema_owned bit = 0, @table_owned bit = 0, @procedure_owned bit = 0;
BEGIN TRY
EXEC(N'CREATE SCHEMA runner_fixture AUTHORIZATION dbo;');
SET @schema_owned = 1;
CREATE TABLE runner_fixture.Cases (value varchar(20) NOT NULL);
SET @table_owned = 1;
EXEC(N'CREATE PROCEDURE [tests].[fixture@recipe_hooks]
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @actual varchar(20), @rows int;

    -- Arrange
    --N/A

    -- Act
    SELECT @rows = COUNT(*) FROM runner_fixture.Cases;
    SELECT @actual = UPPER(value) FROM runner_fixture.Cases;

    -- Assert
    EXEC test.assert_equals N''Exactly one case input'', 1, @rows;
    DECLARE @exact bit = IIF(DATALENGTH(@actual) = 5
        AND CONVERT(varbinary(max), @actual) = 0x5245414459, 1, 0);
    EXEC test.assert_equals N''Uppercase case input'', 1, @exact;
END;');
SET @procedure_owned = 1;
    EXEC test.run @test_names = N'[tests].[fixture@recipe_hooks]',
        @before_all_sql = N'EXEC test.assert_empty_table N''Fixture starts empty'', N''runner_fixture.Cases'';',
        @before_each_sql = N'INSERT runner_fixture.Cases VALUES (''ready'');',
        @after_each_sql = N'DELETE FROM runner_fixture.Cases;',
        @after_all_sql = N'EXEC test.assert_empty_table N''Fixture ends empty'', N''runner_fixture.Cases'';';

    BEGIN TRY
        EXEC test.run @test_names = N'[tests].[fixture@recipe_hooks]',
            @before_each_sql = N'INSERT runner_fixture.Cases VALUES (''ready''); THROW 51091, ''Deliberate partial setup failure'', 1;',
            @after_each_sql = N'DELETE FROM runner_fixture.Cases;',
            @after_all_sql = N'EXEC test.assert_empty_table N''Failed setup was cleaned'', N''runner_fixture.Cases'';';
        EXEC test.fail_no_error;
    END TRY
    BEGIN CATCH
        EXEC test.assert_error N'Partial setup must fail with its original error',
            @expected_number = 51091,
            @expected_message_pattern = N'Deliberate partial setup failure';
    END CATCH;
    EXEC test.assert_empty_table N'No leaked fixture rows', N'runner_fixture.Cases';
END TRY
BEGIN CATCH
    IF @procedure_owned = 1 DROP PROCEDURE [tests].[fixture@recipe_hooks];
    IF @table_owned = 1 DROP TABLE runner_fixture.Cases;
    IF @schema_owned = 1 DROP SCHEMA runner_fixture;
    THROW;
END CATCH;
DROP PROCEDURE [tests].[fixture@recipe_hooks];
DROP TABLE runner_fixture.Cases;
DROP SCHEMA runner_fixture;
```

For [lifecycle details](api.md#testrun), distinguish preflight guards from invalid
static names: an unmatched include name/pattern or duplicate static name can run
hooks before error 50000. Hook SQL must be safe even if no test body runs.
