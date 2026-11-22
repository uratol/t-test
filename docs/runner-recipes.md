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

Pass an existing logger through `@log_proc_name`. This example requires
`[test_output].[log]` outside test containers.

- The custom procedure must accept the named arguments used by the runner; follow
  the full [test.log signature](api.md#testlog), including its optional defaults.
- Case start/completion events carry the full EXEC text in `@data`, including saved
  arguments; completion identifies PASS, FAILED, or ERROR.

```sql
EXEC test.run
    @test_names = N'[tests].[test.assert_null]',
    @log_proc_name = N'[test_output].[log]';
```

Preserve `%1` through `%4` and their `@pN`/`@pN_str` arguments when forwarding
messages; use `@data` for long payloads. The default is `test.log`.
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

The following SQL Server-only block demonstrates scope selection, not a complete
registration or test run:

- `test.set_registration_scope N'session'` selects the caller-owned temporary stores.
- Restore `global` before reusing a pooled connection, including after a failed run;
  Fabric Warehouse always uses global and rejects session selection.

```sql
EXEC test.set_registration_scope @scope = N'session';
-- Register and run cases using the caller-created temporary stores.
EXEC test.set_registration_scope @scope = N'global';
```

For setup/cleanup hooks and their failure behavior, see
[test.run lifecycle hooks](api.md#testrun). No automatic transaction isolation or
hidden SetUp/TearDown discovery is provided.
