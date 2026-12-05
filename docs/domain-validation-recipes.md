# Domain validation test recipes

Each read-only test counts business-rule violations in `dbo.DimCustomer` and asserts
zero. `object@action` names group the checks; they do not generate validation logic.
A warehouse dimension table does not require T-TEST `test.dimension` domains:
these are static tests, with no vector or dimension registrations.

Related pages: [static tests](static-test-recipes.md),
[data-driven tests](data-test-recipes.md), and the [API reference](api.md).
Naming and selection: [discovery and runner recipes](runner-recipes.md).

## Table of contents

- [What object@action means](#what-objectaction-means)
- [Prepare the demo table](#prepare-the-demo-table)
- [Recipe 1: email format](#recipe-1-email-format)
- [Recipe 2: unique names](#recipe-2-unique-names)
- [Discover and run table checks](#discover-and-run-table-checks)
- [Try invalid data safely](#try-invalid-data-safely)
- [Choose the business contract](#choose-the-business-contract)
- [Clean up the demo](#clean-up-the-demo)

## What object@action means

For a physical table, use names such as:

| Test procedure | Tested object | Action / business rule |
| --- | --- | --- |
| `[tests].[dbo.DimCustomer@email_is_valid]` | `[dbo].[DimCustomer]` | `email_is_valid` |
| `[tests].[dbo.DimCustomer@name_is_unique]` | `[dbo].[DimCustomer]` | `name_is_unique` |

`tests` is the procedure's schema. `dbo.DimCustomer@email_is_valid` is its complete
procedure name, including a literal dot and `@`, so keep it inside one pair of
brackets. `dbo` describes the tested object's schema, not a nested procedure schema.
The first `@` separates the object name from the action; the action is a label,
not a reserved operation or a SQL parameter.

Discovery parses the name, not the SQL body. Each procedure still queries
`dbo.DimCustomer` explicitly. The bundled `[tests].[test.test@name_convention]`
validates referenced-object existence separately, not before every targeted run.

The short names `[tests].[DimCustomer@email_is_valid]` and
`[tests].[DimCustomer@name_is_unique]` also run, but are **conceptual names**.
Their parsed object is `DimCustomer`, but target schema/full name are NULL.
No default `dbo` is inferred: they cannot match `@tested_object_schemas = N'dbo'`,
even when their bodies query that schema. Prefer schema-qualified names for tables.
See [discovery metadata](api.md#testtest_procedures) for the public columns.

## Prepare the demo table

Run the complete `install.sql` in an empty, disposable test database. Email uses
[REGEXP_LIKE](https://learn.microsoft.com/en-us/sql/t-sql/functions/regexp-like-transact-sql):
SQL Server 2025 (17.x), compatibility level 170+, or
[Fabric Warehouse regex support (preview)](https://learn.microsoft.com/en-us/fabric/data-warehouse/regular-expressions).
SQL Server 2022 does not have this function; the framework and uniqueness recipe
still support it. Run the blocks in order on a regex-capable engine, including `GO`
client batch separators.

**The setup, invalid-data demonstration, and cleanup are for the disposable demo
only.** For an existing production table, skip those sections and adapt only the
read-only test definitions and targeted runner calls. Review existing procedures
before replacing any test with the same name.

The fixture uses common `varchar` table DDL, without distribution directives,
identity columns or enforced uniqueness. On SQL Server, restore `SET ROWCOUNT 0`
in the calling batch if changed; do not issue it on Fabric.

- `OBJECT_ID` and `THROW` stop this demo from reusing an existing table or test name.
- The three synthetic rows satisfy both rules; neither test modifies these rows.

```sql
IF OBJECT_ID(N'dbo.DimCustomer') IS NOT NULL
    OR OBJECT_ID(N'[tests].[dbo.DimCustomer@email_is_valid]') IS NOT NULL
    OR OBJECT_ID(N'[tests].[dbo.DimCustomer@name_is_unique]') IS NOT NULL
    THROW 51090, 'Use an empty disposable database for the DimCustomer demo.', 1;

CREATE TABLE dbo.DimCustomer (
    CustomerID int NOT NULL,
    CustomerName varchar(100) NULL,
    Email varchar(254) NULL
);

INSERT dbo.DimCustomer (CustomerID, CustomerName, Email)
VALUES (1, 'Customer A', 'customer.a@example.com'),
       (2, 'Customer B', 'customer.b@example.com'),
       (3, 'Customer C', 'customer.c@example.com');
GO
```

## Recipe 1: email format

**Contract:** every row has a non-NULL email matching a basic ASCII email pattern.
This is a format check, not full RFC validation or proof that the mailbox exists.

- `REGEXP_LIKE` checks the whole value using `^` and `$`; `COUNT` includes NULL and
  non-matching emails.
- `test.assert_equals` requires zero invalid emails without modifying table data.

```sql
CREATE OR ALTER PROCEDURE [tests].[dbo.DimCustomer@email_is_valid]
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @invalid_emails int;

    -- Arrange
    --N/A

    -- Act
    SELECT @invalid_emails = COUNT(*)
    FROM dbo.DimCustomer
    WHERE Email IS NULL
        OR NOT REGEXP_LIKE(Email, '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$');

    -- Assert
    EXEC test.assert_equals
        N'DimCustomer emails must match the email pattern', 0, @invalid_emails;
END;
GO
```

NULL, `not-an-email`, `customer@@example.com`, `customer@localhost` and addresses
containing spaces fail. Add stricter pattern restrictions only if the contract needs them.

## Recipe 2: unique names

**Contract:** no customer-name group contains more than one row. Names are not
usually business keys; this example assumes the domain requires unique names.
In a real model, the rule often targets `CustomerID`.

- `GROUP BY` and `HAVING` find duplicate-name groups; the outer `COUNT` counts them.
- `test.assert_equals` requires zero duplicate groups, without relying on a UNIQUE
  constraint or adding normalization.

```sql
CREATE OR ALTER PROCEDURE [tests].[dbo.DimCustomer@name_is_unique]
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @duplicate_name_groups int;

    -- Arrange
    --N/A

    -- Act
    SELECT @duplicate_name_groups = COUNT(*)
    FROM (
        SELECT CustomerName
        FROM dbo.DimCustomer
        GROUP BY CustomerName
        HAVING COUNT(*) > 1
    ) AS duplicate_names;

    -- Assert
    EXEC test.assert_equals
        N'DimCustomer names must be unique', 0, @duplicate_name_groups;
END;
GO
```

Two rows named `Customer A` form one duplicate group. Case sensitivity follows the
column collation and can differ between databases. NULLs also form a group: a single
NULL is not rejected, but repeated NULLs fail uniqueness. SQL grouping/padding rules
apply; requiredness and explicit normalization are separate business decisions.

## Discover and run table checks

Inspect discovery metadata before choosing selectors:

- `test.test` exposes parsed names for procedures in the default `tests` container.
- These filters show this table's two rules without executing either procedure.

```sql
SELECT test_proc_full_name, tested_object_full_name, tested_action
FROM test.test
WHERE tested_object_schema_name = N'dbo'
    AND tested_object_name = N'DimCustomer'
ORDER BY tested_action;
```

`@test_schemas` selects procedure containers; `@tested_object_schemas` filters the
tested object's **main schema**, not a particular table. The name pattern selects
this table's action-based rule family, including new `dbo.DimCustomer@...` procedures.

- An exact `@test_names` call runs one rule. The table pattern runs every matching
  action; `%` is a SQL LIKE wildcard, not an instruction to iterate table rows.
- The schema-only call runs rules for **all** `dbo` objects in `tests`; constrain
  it when that container holds unrelated tests.

```sql
EXEC test.run @test_names = N'[tests].[dbo.DimCustomer@email_is_valid]';

EXEC test.run @test_names = N'[tests].dbo.DimCustomer@%';

EXEC test.run @test_schemas = N'tests', @tested_object_schemas = N'dbo';
```

With only these two table rules installed, the calls report one, two, and two PASS
cases. Each procedure is one case, not one case per customer; no registration reset
or lifecycle hook is needed.

## Try invalid data safely

In the disposable fixture, row 4 has a malformed email and row 5 repeats `Customer A`.
First prove that each rule independently raises its expected assertion, then expect
two failed cases from the combined runner, not missing-object/column errors.

- Direct rule calls plus `test.assert_error` verify each assertion's number and
  message; `test.fail_no_error` rejects a validator that silently passes.
- Targeted DELETE removes only the two added demo rows, then the rules must pass
  again. The runner's aggregate 70000 alone does not prove both rules failed.

```sql
INSERT dbo.DimCustomer (CustomerID, CustomerName, Email)
VALUES (4, 'Customer D', 'not-an-email'),
       (5, 'Customer A', 'customer.a2@example.com');

BEGIN TRY
    BEGIN TRY
        EXEC [tests].[dbo.DimCustomer@email_is_valid];
        EXEC test.fail_no_error;
    END TRY
    BEGIN CATCH
        EXEC test.assert_error N'The email rule must reject the malformed email',
            @expected_number = 70001,
            @expected_message_pattern = N'Unit-test fail: DimCustomer emails must match the email pattern%';
    END CATCH;

    BEGIN TRY
        EXEC [tests].[dbo.DimCustomer@name_is_unique];
        EXEC test.fail_no_error;
    END TRY
    BEGIN CATCH
        EXEC test.assert_error N'The uniqueness rule must reject the repeated name',
            @expected_number = 70001,
            @expected_message_pattern = N'Unit-test fail: DimCustomer names must be unique%';
    END CATCH;

    BEGIN TRY
        EXEC test.run @test_names = N'[tests].[dbo.DimCustomer@email_is_valid]|[tests].[dbo.DimCustomer@name_is_unique]';
        EXEC test.fail_no_error;
    END TRY
    BEGIN CATCH
        EXEC test.assert_error N'The two rejected rules must fail the combined run',
            @expected_number = 70000;
    END CATCH;
END TRY
BEGIN CATCH
    DELETE dbo.DimCustomer WHERE CustomerID IN (4, 5);
    THROW;
END CATCH;

DELETE dbo.DimCustomer WHERE CustomerID IN (4, 5);
EXEC test.run @test_names = N'[tests].dbo.DimCustomer@%';
```

## Choose the business contract

| Additional rule | Query violations to count |
| --- | --- |
| `dbo.DimCustomer@name_is_present` | NULL or blank names. |
| `dbo.DimCustomer@customer_id_is_unique` | Duplicate business-key groups. |
| `dbo.DimCustomer@status_is_allowed` | Values outside an approved set, with an explicit NULL policy. |
| `dbo.DimCustomer@date_range_is_valid` | Rows whose start date is after their end date. |
| `dbo.DimCustomer@country_reference_exists` | Non-NULL foreign keys without a matching reference row. |

Keep one independently diagnosable invariant per procedure, even when its query
needs several predicates.

Both shown rules pass on an empty table. Add a separate `has_rows` rule if a
populated dimension is required. For slowly changing dimensions, specify whether
the rule covers history or only current rows; repeated historical names or keys
may be valid. Apply the intended row filter explicitly.

Run validations after a load against stable data, with permission to see all
relevant rows. Row-level security or filters limit what is checked. These tests
check current data, not a constraint definition, and do not prevent a later
invalid write. Unit tests of an ETL transformation or validator need controlled
inputs and independently specified expected outputs; see the other recipes.

Native checks do not establish actual Fabric Warehouse execution.

## Clean up the demo

Skip this section for an existing application table. Drop only objects created
for this disposable example, with test procedures removed before their table.

- `DROP PROCEDURE IF EXISTS` removes the two demo rules from discovery.
- No `test.clear_registrations` call is needed: these static tests registered
  no vectors or domains, and no framework object or shared registration is reset.

```sql
DROP PROCEDURE IF EXISTS [tests].[dbo.DimCustomer@email_is_valid];
DROP PROCEDURE IF EXISTS [tests].[dbo.DimCustomer@name_is_unique];
DROP TABLE IF EXISTS dbo.DimCustomer;
```
