# T-TEST

A lightweight, pure T-SQL testing framework with one installer for SQL Server 2022+
and Microsoft Fabric Warehouse. No CLR or external test runner is required.

Write a procedure, check its results with `test.assert_*`, then run it with `test.run`.
Use a dedicated test database: T-TEST does not provide automatic isolation or mocking.

## Documentation

| Start here | What it explains |
| --- | --- |
| [Assertion recipes](docs/assertion-recipes.md) | All fourteen assertions, including LIKE, NULL, errors, tables and schemas |
| [Static test recipes](docs/static-test-recipes.md) | Complete Arrange / Act / Assert tests with fixed inputs |
| [Data-driven recipes](docs/data-test-recipes.md) | Paired inputs and expectations registered with `test.vector` |
| [Dimension recipes](docs/dimension-test-recipes.md) | Independent parameter domains and their combinations |
| [Domain validation](docs/domain-validation-recipes.md) | Read-only `DimCustomer` checks for email format and unique names |
| [Discovery and runner recipes](docs/runner-recipes.md) | Naming, private helpers, suites, selectors, hooks, logger and scope |
| [API reference](docs/api.md) | Signatures, comparison rules, limits and platform restrictions |
| [Testing guide](docs/testing-guide.md) | Optional packages, SQL Server release checks and Warehouse verification |
| [Behavior changes](CHANGES.md) | Upgrade history and [API naming migration](CHANGES.md#api-naming-cleanup) |

## Quick start

### 1. Install

Run the complete [install.sql](install.sql) in your test database. For SQL Server
with Windows authentication, replace the connection placeholders:

```powershell
sqlcmd -S '<server>' -d '<test_database>' -E -b -i .\install.sql
```

In the Fabric SQL query editor, run the entire script as supplied. Installation
uses one guarded server batch with nested compilation batches; do not split it.
It needs permission to create schemas, tables, views, functions and procedures.
Run outside a transaction, with SQL Server implicit transactions OFF, and stop on
errors. Rejected preflight leaves caller state unchanged, but accepted deployment
is not atomic: a later failure can leave partially updated objects.
Serialize install/uninstall operations for a database; concurrent deployment or
registration edits during deployment are not supported. Interrupted verification
wrappers are recovered on the next install or uninstall. Their exact
`replicate@install_<32hex>` names plus the installer ownership marker are reserved;
unmarked user lookalikes are not removed.

Installation creates `test` for framework APIs and `tests` for your test procedures.
On SQL Server it runs **17 basic procedures / 25 default cases**, including four POWER vectors
and six REPLICATE combinations. Existing user tests and saved registrations are
preserved. Installation runs only shipped basic procedures; saved vectors for those
procedures can change the case count.
Warehouse skips the native-only resultset and spatial/data-types tests and runs
15 procedures / 23 default cases. Shared discovery/catalog checks use JSON_OBJECT
and STRING_AGG, not nested FOR JSON. REPLICATE domains belong to a temporary
verification wrapper; saved domains and their extra metadata are never deleted.

`install.sql` is the authoritative framework source.
Native installation probes JSON_OBJECT/OPENJSON before changing definitions
(normally compatibility 130+). Installed optional STDEV suites also require
GENERATE_SERIES (normally compatibility 160+); their installer checks it before DDL.
Native uninstall, like installation/execution, requires IMPLICIT_TRANSACTIONS OFF.

There is no SSDT project or
DACPAC build. On upgrades, rerun installed optional-package installers when API
names change. Keep package definitions aligned with the root installer's
compatibility refreshes.

### 2. Write a small test

Use a dedicated assertion rather than a plain comparison or a manual failure check.
Prepare independent expectations in Arrange, exercise the behavior in Act, and
assert the result in Assert. A read-only test needs no transaction or cleanup wrapper.

- `test.assert_equals` requires the actual magnitude to equal the literal 7.
- `test.run` executes the named procedure and reports its outcome.

```sql
CREATE OR ALTER PROCEDURE [tests].[abs@quick_start]
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @input int, @actual int;

    -- Arrange
    SET @input = -7;

    -- Act
    SET @actual = ABS(@input);

    -- Assert
    EXEC test.assert_equals N'ABS(-7) must be 7', 7, @actual;
END;
GO
EXEC test.run @test_names = N'[tests].[abs@quick_start]';
```

Expected: one PASS. The name is conceptual: it does not require a database object
named `abs`. For a physical object, use `[tests].[schema.object@action]`; the action
is optional. See [naming rules](docs/runner-recipes.md#name-a-physical-or-conceptual-test).

### 3. Select what to run

`test.run` without selectors runs every procedure in `tests`, including installed
optional and user tests. Use dedicated containers and narrow patterns.

- `@test_names` selects exact names or SQL LIKE patterns; `@max_failures` stops early.
- Explicit names can select other containers; `@test_schemas` selects their schemas.

```sql
EXEC test.run;
EXEC test.run @test_names = N'[tests].[abs@quick_start]', @max_failures = 1;
```

The runner reports `test`, `duration, s`, `status` and `failure_reason`, with a duration
summary by tested-object schema. Both assertion failures and unexpected exceptions
have `FAIL` status; a failing run raises an error. A directly executed test procedure
does not invoke runner hooks or replay saved parameter cases.

For exclusions, schema filters, custom loggers and lifecycle hooks, use the
[runner recipes](docs/runner-recipes.md) and [runner API](docs/api.md#testrun).
`@test_schemas` means test containers; `@tested_object_schemas` means the parsed
tested object's main schema, including the special `private` grouping.

## Choose a test shape

Keep fixed invariants static. Use vectors for paired input/expected values and
dimensions only when every cross-combination is meaningful.

`test.vector` and `test.dimension` register cases; they do not execute tests or
create missing stores. Register before `test.run`, and reset only your own test
with `test.clear_registrations @test_name = ...` when rebuilding its cases.
Repeated vectors append cases; repeated dimension definitions are errors.
Explicit vectors add to a dimension product rather than multiplying it.

Global registrations are permanent and shared within the database. SQL Server
also supports caller-created session stores; Fabric Warehouse uses global only.
Missing stores can warn and skip registration, so inspect planned/executed cases.
Avoid `test.clear_all_registrations` in samples or shared setup.
See [registration and scope](docs/runner-recipes.md#choose-global-or-session-registrations).

## Comparison rules

Prefer the [dedicated assertion](docs/assertion-recipes.md) that proves the contract.
Assertions use `EXEC`; `is_*` functions return bits without failing a test.
Compute expression arguments into variables before passing them to procedures.

Use `assert_float_equals` for FLOAT tolerance, `assert_null`/`assert_not_null` for
presence, and `assert_like` for SQL patterns. Predicates/counts are a fallback when
no dedicated assertion fits, such as NOT LIKE or regex.

### JSON result comparison

Equality uses SQL text/collation/padding rules and limited numeric shortcuts; it
is not byte-exact or arbitrary-precision equality. Shallow JSON comparison ignores
property order but preserves row order, duplicate counts and raw numeric spelling.
See [equality limits](docs/api.md#testis_equal) and
[JSON comparison](docs/api.md#testis_json_equal).

Schema assertions compare ordered column names and types, not values, row counts,
nullability or collation. Do not substitute schema checks for required data checks.
See [query/table examples](docs/assertion-recipes.md).

## Safety and platform notes

Run installation, uninstallation and `test.run` outside caller transactions.
On SQL Server, implicit transactions must be OFF and `ROWCOUNT` must be 0; restore
those settings in the calling batch if changed. Do not issue `SET ROWCOUNT` on Fabric.
Direct runner calls inherit session settings; the SQL Server installer scopes
`XACT_ABORT OFF` for verification. See [installation behavior](CHANGES.md#shared-installer-for-sql-server-and-fabric).

Tests that modify data must own their fixtures and cleanup. Optional
`@before_all_sql`, `@before_each_sql`, `@after_each_sql` and `@after_all_sql` hooks
coordinate setup/cleanup without automatic transactions or hidden SetUp discovery.
Cross-session and external effects are not automatically undone by rollback.
See the [hook parameters and failure rules](docs/api.md#testrun).

Schema assertions require schema-qualified object references (`dbo.Customer`, not
`Customer`) and [metadata-probe permissions](docs/api.md#testassert_query_schemas_equal).
CTE names and derived-table aliases remain unqualified.

**Fabric restrictions matter:** session registration is unavailable; table assertions
require persistent tables/views, not `#temp` inputs. Scalar `FOR JSON` result capture
is not a validated Warehouse path. SELECT-star sample operators require Fabric.
The email recipe uses native regex requiring SQL Server 2025/compatibility 170+
or Warehouse regex support (preview), not SQL Server 2022.
Native SQL Server success does not prove Fabric execution.

[uninstall.sql](uninstall.sql) removes framework modules and the 72 shipped
basic/framework/catalog/STDEV procedures. It retains schemas, custom tests and
registration tables/data; custom tests need the framework reinstalled.

## Packages and verification

Install optional packages after the framework, then run their paired execution scripts.
They cover framework regressions, catalog comparisons, STDEV and Fabric SELECT-star.
The [testing guide](docs/testing-guide.md) lists installers, runners, prerequisites
and expected results.

For the complete local SQL Server release check:

```powershell
.\tests\regression\run-regression-tests.ps1 -Server '.\SQLEXPRESS' -ObjectCoverage -MutationChecks
```

This requires database-creation and Extended Events permissions and uses only fresh
owned databases. Object execution and selected mutation checks are not measured
line/branch coverage. Fabric execution needs a separate Warehouse run.

## CI

Run tests after deployment using your endpoint's authentication:

```powershell
sqlcmd -S '<server>' -d '<test_database>' -E -b -Q 'EXEC test.run;'
```

This example uses Windows authentication. `-b` gives the pipeline a nonzero exit
code on errors; no CI workflow is included.

## Contributing and examples

Update framework definitions in `install.sql` and matching tests. Optional packages
keep their own definitions. Run the relevant checks from the
[testing guide](docs/testing-guide.md), then submit a PR.
The repository [T-TEST skill](.github/skills/t-test/SKILL.md) guides agent authoring
without replacing the API or human-readable recipes.

For a working application example, see [t-chess](https://github.com/uratol/t-chess).

## License

[MIT](LICENSE.txt)
