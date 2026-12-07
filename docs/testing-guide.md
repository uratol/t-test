# Testing and optional packages

This guide covers framework verification, not authoring application tests.
Start with the [README](../README.md), [assertion examples](assertion-recipes.md)
and [API](api.md) for normal usage. Commands run from the repository root.

Use a dedicated database and coordinate global registration/schema changes.
Native SQL Server checks do not verify Fabric operators or every Warehouse data
path. An earlier user-reported Fabric installer/framework run preceded the additional
assertions; it does not establish current coverage of every package or context.

## Basic installer verification

On SQL Server, the complete `install.sql` deploys the framework and executes **17 basic procedures /
25 cases** with default registrations: fifteen static cases, four POWER vectors
and six temporary REPLICATE combinations. Existing user tests are not executed.
The naming validator still inspects names in the `tests` container.

Installation provisions missing vector storage, preserves compatible saved rows,
and inserts only missing standard POWER cases. Verification reads saved global vectors.
It registers REPLICATE domains only for an owned verification wrapper that calls
the shipped procedure, leaving saved domains and extended metadata untouched, and
removes dimension storage only if verification created it. Saved vectors can
therefore change the basic case count.
Warehouse explicitly skips the native-only resultset and data-types cases:
15 basic procedures / 23 default cases. Discovery and catalog checks serialize
with JSON_OBJECT/STRING_AGG. These platform changes are native-checked definitions,
not evidence of a Warehouse run.
Run one deployment operation per database at a time. An attention/timeout can
bypass SQL CATCH; rerunning install or uninstall reclaims only exact, ownership-marked
verification wrappers and their registrations. User procedures merely sharing the
prefix are preserved.

| Basic test | Checks |
| --- | --- |
| `test.test` | Discovery and temporary-procedure metadata |
| `test.test@name_convention` | Naming and referenced objects |
| `test.format_message` | Substitutions, explicit formatting and logger smoke check |
| `test.throw` | Native/raw failures, sentinel and error assertions |
| `test.assert_equals` | Values, NULLs and caught mismatch |
| `test.assert_float_equals` | Tolerance, NULLs and invalid/extreme inputs |
| `test.assert_resultset_equals` | SQL Server-only ordered data, changed values and NULL versus absent columns |
| `test.assert_query_schemas_equal` | Schemas, signatures, CTEs and caught mismatches |
| `test.assert_error` | Error number, LIKE message, state and invalid/sentinel contexts |
| `test.assert_not_null` | Ordinary/empty bytes and NULL rejection |
| `test.assert_null` | NULL and non-NULL rejection |
| `test.is_equal` | Scalar shortcuts and direct ordered/raw JSON comparisons |
| `sys.objects@tables` | All 12 shared catalog columns plus schema name |
| `stdev@basic` | Known sample deviation and one/zero-value boundaries |
| `data_types@basic` | SQL Server-only numeric, temporal, text, binary, GUID, NULL and spatial rows |
| `power@vectors` | `2,3,8`, `3,2,9`, `5,0,1`, `-2,3,-8` |
| `replicate@dimensions` | Two counts by three strings: six byte-length checks |

These are functional self-tests, not measured line/branch coverage. Framework
self-tests sometimes use independent comparisons/native failures so a broken
assertion cannot validate itself; application tests should prefer dedicated assertions.
See [behavior changes](../CHANGES.md) for installation guards, legacy retirement
and platform-specific error handling.

## Optional packages

Run each installer after `install.sql`, then its paired runner. Optional installers
define procedures without executing the package tests; runner scripts select their
own groups rather than requiring unfiltered `test.run`.

| Package | Install | Additional procedures | Run | Expected default scope |
| --- | --- | ---: | --- | --- |
| Framework regression | [Installer](../tests/regression/install-framework-coverage-tests.sql) | 16 | [Runner](../tests/regression/run-framework-coverage-tests.sql) | 49 scenario groups; 33 positive/basic procedures, 41 cases |
| Catalog | [Installer](../tests/samples/catalog/install-compare-resultset-tests.sql) | 12 | [Runner](../tests/samples/catalog/run-compare-resultset-tests.sql) | 13 `sys` comparisons, including the basic tables test |
| STDEV | [Installer](../tests/samples/stdev/install-stdev-tests.sql) | 27 | [Runner](../tests/samples/stdev/run-stdev-tests.sql) | 28 conceptual `stdev` cases, including basic |
| Fabric SELECT-star | [Installer](../tests/samples/select-star/install-select-star-tests.sql) | 18 | [Runner](../tests/samples/select-star/run-select-star-tests.sql) | 50 cases: 30 schema vectors, four schema/data vectors, 16 static contexts |

Basic/framework/catalog/STDEV total 72 distinct procedures; SELECT-star is separate.
Reinstalling the framework still runs only basic verification.

Catalog selects tested-object main schema `sys`; STDEV selects `[tests].stdev@%`;
SELECT-star uses container `select_star`. The framework runner deliberately keeps a
positive-test list so it does not execute unrelated user procedures or failing probes.

The STDEV installer replaces its corresponding legacy `math.stdev@...` procedures.
The SELECT-star installer retires 34 replaced standalone procedures, including CTAS
tests; CTAS materialization is no longer covered. Its runner resets only its two shared
tests and registers 34 vectors through `test.vector`, preserving unrelated rows.
The package uses global scope only. Repeating runs does not duplicate cases.
The four data cases select the stable `test.run` catalog row; their persistent-view
comparisons use `assert_equals_table`, not scalar FOR JSON. Fabric execution still
needs separate endpoint validation.

Standalone [vector tests](../tests/regression/vector-tests.sql) and
[dimension tests](../tests/regression/dimension-tests.sql) cover 37 and 29 scenarios.
They create and clean their own disposable fixtures.

## SQL Server release check

- The harness creates and drops only two fresh owned databases, including a
  width-insensitive Japanese-collation assertion database.
- `-ObjectCoverage` requires every installed framework function/procedure to execute;
  `-MutationChecks` requires selected broken implementations to be detected.

```powershell
.\tests\regression\run-regression-tests.ps1 -Server '.\SQLEXPRESS' -ObjectCoverage -MutationChecks
```

Requirements: PowerShell, `sqlcmd`, Windows authentication, SQL Server 2022+ and
permission to create databases. Object coverage additionally requires
`ALTER ANY EVENT SESSION` and `VIEW SERVER PERFORMANCE STATE`.
Omit `-ObjectCoverage` when those permissions are unavailable.
Large dimension-limit cases can take several minutes.

The release check includes installation/uninstallation, API/assertion/vector/dimension
regressions, runner behavior, catalog/STDEV and all 72 bundled procedures / 80 cases.
SELECT-star is installed and checked for packaging/schema behavior, but its
Fabric-specific operators are not executed locally. Group counts overlap; do not
add them into a coverage percentage.

Extended Events measures 34 framework objects: nine scalar functions and twenty-five
procedures. It filters to the owned database/object IDs and collects no SQL statement
text. Missing objects/events, event loss or truncation fail the check; histogram
collisions can underreport and also fail it. UDF inlining is disabled only for owned
measurement and restored before mutation checks; the event session is cleaned up.

Sixteen mutation controls disable selected assertions/helpers, logging, the equality
alias, targeted/all reset and the runner while preserving signatures. Each must be
detected; original definitions are restored and rechecked. Assertion failure cleanup
is checked in the same session. This is selected mutation testing and
**object-execution coverage**, not measured line/branch coverage or a comprehensive
mutation score. No checked-in CI or line/branch coverage configuration is included.

## Focused checks

| Harness | Scope |
| --- | --- |
| [api-tests.sql](../tests/regression/api-tests.sql) | Signatures, named calls, registration and seven independent equality-alias cases |
| [assertion-tests.sql](../tests/regression/assertion-tests.sql) | 184 cases for data/schema assertions, comment-aware delimiters and quoted tokens, serialized JSON identity, FLOAT boundaries, error-pattern limits, SQL whitespace, qualified metadata, transactional cleanup, Unicode discovery, signatures, duplicate rows and binary lengths |
| [logger-tests.ps1](../tests/regression/logger-tests.ps1) | 27 exact output cases for assigned/unassigned placeholders, variant collation metadata, formatter-marker values, literal ASCII tokens versus fullwidth characters, NULL, formatting, chunks, trailing spaces, Unicode and metadata |
| [installation-tests.ps1](../tests/regression/installation-tests.ps1) | Continued-client and caught transaction rejection, implicit rejection, scoped settings, mixed-case public-vector upgrades, stranded-key recovery, legacy retirement and repeated uninstall |
| [installation-cancellation-tests.ps1](../tests/regression/installation-cancellation-tests.ps1) | Actual native timeout attention at a test-only pause; reinstall/uninstall recover marked wrappers and preserve unmarked user lookalikes |
| [deployment-prerequisite-tests.ps1](../tests/regression/deployment-prerequisite-tests.ps1) | Native compatibility rejection before mutation, unrelated STDEV-name preservation, implicit uninstall and persistent-view data negatives |
| [runner-tests.ps1](../tests/regression/runner-tests.ps1) | Discovery, filters, registrations, hooks, localized failure classification, executable logger/session/fixture recipes and negative-domain controls; no Fabric syntax or email regex execution |
| [select-star-package-tests.ps1](../tests/regression/select-star-package-tests.ps1) | Definition-only install, repeatable registration and native schema match/mismatch |

Vector/dimension regression suites exercise global clear-all in the fresh owned
release database. Standalone execution requires an unextended two-column vector
registry; extended registries are rejected before mutation, not silently stripped
of metadata. Do not run these destructive suites against shared/customer data.
The release also seeds and verifies owned PK/FK/CHECK/DEFAULT catalog fixtures,
so constraint examples compare nonempty rows.

The release harness includes these checks. When running individual PowerShell
harnesses, supply their required endpoint/database arguments and use an existing
dedicated database. Some reinstall the framework; run installation checks before
optional-package installation. Scripts resolve dependencies relative to themselves.

## Extended Warehouse framework checks

Run the full [framework installer](../tests/regression/install-framework-coverage-tests.sql)
and then the full [framework runner](../tests/regression/run-framework-coverage-tests.sql)
in one dedicated test-Warehouse session, including every `GO` batch.
The installer adds sixteen positive procedures and missing standard global vectors,
including six typed-argument cases; repeated installation preserves saved definitions.

The Warehouse runner executes fifteen supported basic procedures and sixteen additional positive
procedures, plus disposable scenario probes. It covers assertions/errors, JSON
equality, formatting, logging, argument binding, scope and runner lifecycle behavior.
Fabric skips mutable-session-scope checks; native exact logger output has a separate
27-case PowerShell harness.

Use only standard registrations for selected procedures: missing cases require
reinstallation, and extra vectors/domains break the strict 39-case Warehouse expectation
(41 on SQL Server).
Unrelated registrations are neither selected nor cleared. Pre-existing caller
`#test_vectors`/`#test_dimension_values` tables are rejected without changing them.
SQL Server restores caller scope;
Fabric uses global only.

Expected on Warehouse: **49 scenario groups, 31 positive/basic procedures / 39 cases, `PASSED`,
zero failed groups and zero known bugs**. Inspect both final grids:
`scenario/status/detail` and `coverage_result/failed_groups/known_bug_groups`.
The last column is retained for result-shape compatibility, not a known-bug allowance.
SQL Server includes both native-only basics and expects **33 procedures / 41 cases**
within the same 49 scenario groups.

Deliberate duplicate probes emit error 50000 outside TRY/CATCH. A query editor can
flag those batches as failed: continue through the final batch and inspect the grids.
Real failures raise 51099 after cleanup; an incomplete run cannot report success.
Do not run concurrent schema changes. The naming validator still inspects existing
test names; default-discovery probes exclude user tests. Pipe-containing names are
rejected because the exclusion list cannot encode them safely.

Successful runs retain positive procedures only and remove owned probe objects.
If cancelled, use the procedure-cleanup portion of the final batch before an
unfiltered run. To extend coverage, add positive procedures and their full names
to the script's `@positive` list. Tests using scalar `FOR JSON` capture or Fabric-only
operators still require actual Warehouse validation; a native pass is not proof.
