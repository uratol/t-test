# SQL Server 2022+ install/uninstall regressions in the specified dedicated database.
# Reinstalls the framework and checks guards, legacy retirement and non-destructive cleanup.
# Runs uninstall twice: execute before optional package installation, or use run-regression-tests.ps1.
param(
    [Parameter(Mandatory)] [string] $Server,
    [Parameter(Mandatory)] [string] $Database
)
$ErrorActionPreference = 'Stop'
$installer = Get-Content -Raw (Join-Path $PSScriptRoot '..\..\install.sql')
$uninstaller = Get-Content -Raw (Join-Path $PSScriptRoot '..\..\uninstall.sql')
$legacyOwned = $false
$lifecycleOwned = $false
$restoreFramework = $false
$createdDimensionStore = $false
$upgradeOwned = $false
$annotationOwned = $false
$schema = 'installation_probe_' + [guid]::NewGuid().ToString('N')
$annotationName = $schema + '_annotation'
$annotationConstraint = $schema + '_reject'
$installBatches = @([regex]::Split($installer, '(?im)^\s*GO\s*$') | Where-Object { $_.Trim() })

function Invoke-InstallationSql([string] $Sql, [switch] $AllowGuardErrors) {
    $file = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($file, $Sql)
        $arguments = @('-S', $Server, '-d', $Database, '-E', '-C', '-l', '10', '-i', $file)
        if (-not $AllowGuardErrors) {
            $arguments += '-b'
        }
        $output = & sqlcmd @arguments 2>&1
        $result = $output -join "`n"
        if ($LASTEXITCODE -ne 0 -or ($AllowGuardErrors -and
                ($output | Where-Object { "$_" -match '^Msg (?!50000,)\d+' }))) {
            throw ($output | Select-Object -Last 20 | Out-String)
        }
        return $result
    }
    finally {
        Remove-Item -LiteralPath $file
    }
}

$schemaResult = Invoke-InstallationSql "PRINT N'INSTALL_SCHEMA:' + QUOTENAME(SCHEMA_NAME(SCHEMA_ID(N'tests')));"
$schemaMatch = [regex]::Match($schemaResult, '(?m)^INSTALL_SCHEMA:(.+)\r?$')
if (-not $schemaMatch.Success) { throw 'Install the framework before running installation checks.' }
$testSchemaQuoted = $schemaMatch.Groups[1].Value.Trim().Replace("'", "''")

$null = Invoke-InstallationSql @"
IF OBJECT_ID(N'test.run', N'P') IS NULL
    THROW 51090, 'Install the framework before running installation checks.', 1;
IF OBJECT_ID(N'test.error') IS NOT NULL
    THROW 51090, 'Legacy fixture collision; nothing was changed.', 1;
IF OBJECT_ID(N'test.set_scope') IS NOT NULL OR OBJECT_ID(N'test.reset') IS NOT NULL
    OR OBJECT_ID(N'test.is_float_equals') IS NOT NULL
    OR OBJECT_ID(N'test.assert_schema') IS NOT NULL OR OBJECT_ID(N'test.assert_query_schemas_equal') IS NOT NULL
    OR OBJECT_ID(N'test.assert_schema_signature') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.assert_query_schemas_equal]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.set_scope@fc_context]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.set_registration_scope@fc_context]') IS NOT NULL
    OR OBJECT_ID(N'test.normalize_json') IS NOT NULL OR OBJECT_ID(N'test.normalize_number') IS NOT NULL
    OR OBJECT_ID(N'test.openjson_compare_value') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.normalize_json@fc_normalization]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.normalize_json@fc_numbers]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.normalize_number@fc_numbers]') IS NOT NULL
    OR EXISTS (SELECT 1 FROM test.test_vectors
        WHERE procedure_name IN (N'$testSchemaQuoted.[test.set_scope@fc_context]', N'$testSchemaQuoted.[test.set_registration_scope@fc_context]',
            N'$testSchemaQuoted.[test.assert_query_schemas_equal]', N'$testSchemaQuoted.[test.assert_schema_equals]'))
    THROW 51090, 'Run lifecycle checks before optional scope-test installation.', 1;
IF OBJECT_ID(N'test.test_dimension_values', N'U') IS NOT NULL
    EXEC(N'IF EXISTS (SELECT 1 FROM test.test_dimension_values
        WHERE procedure_name IN (N''$testSchemaQuoted.[test.set_scope@fc_context]'', N''$testSchemaQuoted.[test.set_registration_scope@fc_context]'',
            N''$testSchemaQuoted.[test.assert_query_schemas_equal]'', N''$testSchemaQuoted.[test.assert_schema_equals]''))
        THROW 51090, ''Scope-test dimension fixture collision; nothing was changed.'', 1;');
"@

# Arrange
$callerSetup = @"
SET XACT_ABORT OFF;
CREATE TABLE #installation_caller (value int, options int, log_definition nvarchar(max));
SELECT procedure_name, parameters INTO #installation_vectors FROM test.test_vectors WHERE 1 = 0;
BEGIN TRAN;
EXEC(N'CREATE FUNCTION test.error() RETURNS int AS BEGIN RETURN 123; END;');
EXEC(N'ALTER PROCEDURE test.log @message nvarchar(max) = NULL AS RETURN;');
DELETE test.test_vectors WHERE procedure_name =
    QUOTENAME(OBJECT_SCHEMA_NAME(OBJECT_ID(N'$testSchemaQuoted.[power@vectors]'))) + N'.'
    + QUOTENAME(OBJECT_NAME(OBJECT_ID(N'$testSchemaQuoted.[power@vectors]')));
INSERT #installation_vectors SELECT procedure_name, parameters FROM test.test_vectors;
INSERT #installation_caller VALUES (42, @@OPTIONS, OBJECT_DEFINITION(OBJECT_ID(N'test.log')));
GO
"@
$callerAssert = @"
GO
-- Assert
DECLARE @preserved bit = IIF(@@TRANCOUNT = 1
    AND XACT_STATE() = 1
    AND EXISTS (SELECT 1 FROM #installation_caller WHERE value = 42 AND options = @@OPTIONS), 1, 0);
DECLARE @modules_preserved bit = IIF(OBJECT_ID(N'test.run', N'P') IS NOT NULL
    AND OBJECT_ID(N'$testSchemaQuoted.[test.assert_equals]', N'P') IS NOT NULL
    AND OBJECT_ID(N'test.error', N'FN') IS NOT NULL
    AND EXISTS (SELECT 1 FROM #installation_caller
        WHERE CONVERT(varbinary(max), log_definition) =
            CONVERT(varbinary(max), OBJECT_DEFINITION(OBJECT_ID(N'test.log')))), 1, 0);
DECLARE @vectors_preserved bit = IIF(NOT EXISTS (
    SELECT procedure_name, parameters, COUNT_BIG(*) FROM test.test_vectors GROUP BY procedure_name, parameters
    EXCEPT SELECT procedure_name, parameters, COUNT_BIG(*) FROM #installation_vectors GROUP BY procedure_name, parameters)
    AND NOT EXISTS (
    SELECT procedure_name, parameters, COUNT_BIG(*) FROM #installation_vectors GROUP BY procedure_name, parameters
    EXCEPT SELECT procedure_name, parameters, COUNT_BIG(*) FROM test.test_vectors GROUP BY procedure_name, parameters), 1, 0);
IF @@TRANCOUNT > 0 ROLLBACK;
IF @preserved = 0
    THROW 51099, 'A lifecycle guard damaged the caller transaction.', 1;
IF @modules_preserved = 0
    THROW 51099, 'A rejected lifecycle script changed module definitions or legacy objects.', 1;
IF @vectors_preserved = 0
    THROW 51099, 'A rejected lifecycle script changed shared registrations.', 1;
PRINT 'PASS: caller transaction preserved.';
"@

foreach ($xactAbort in @('OFF', 'ON')) {
    foreach ($script in @(
        @{ Name = 'install.sql'; Text = $installer; Guards = 1 },
        @{ Name = 'uninstall.sql'; Text = $uninstaller; Guards = 1 }
    )) {
        # Arrange
        $setup = $callerSetup.Replace('SET XACT_ABORT OFF;', "SET XACT_ABORT $xactAbort;")

        # Act: deliberately continue across GO after guard errors, as an editor can.
        $result = Invoke-InstallationSql ($setup + "`n" + $script.Text + "`n" + $callerAssert) -AllowGuardErrors

        # Assert
        $guardPattern = '(?m)^Run ' + [regex]::Escape($script.Name) + ' outside a transaction\.\r?$'
        if ($result -notmatch '(?m)^PASS: caller transaction preserved\.\r?$' -or
                [regex]::Matches($result, '(?m)^Msg 50000,').Count -ne $script.Guards -or
                [regex]::Matches($result, $guardPattern).Count -ne $script.Guards) {
            throw "$($script.Name) did not reject and preserve the caller transaction with XACT_ABORT $xactAbort."
        }
    }

    foreach ($guard in @(
        @{ Text = $installBatches[0]; Message = 'Run install.sql outside a transaction.' },
        @{ Text = $uninstaller; Message = 'Run uninstall.sql outside a transaction.' }
    )) {
        # Arrange
        $expectedOption = if ($xactAbort -eq 'ON') { 16384 } else { 0 }

        # Act
        $null = Invoke-InstallationSql @"
SET XACT_ABORT $xactAbort;
CREATE TABLE #uninstall_caller (value int);
BEGIN TRAN;
INSERT #uninstall_caller VALUES (42);
DECLARE @error int = 0, @message nvarchar(max);
BEGIN TRY
$($guard.Text)
END TRY
BEGIN CATCH
    SELECT @error = ERROR_NUMBER(), @message = ERROR_MESSAGE();
END CATCH;

-- Assert
DECLARE @preserved bit = IIF(@@TRANCOUNT = 1 AND XACT_STATE() = 1
    AND EXISTS (SELECT 1 FROM #uninstall_caller WHERE value = 42)
    AND (@@OPTIONS & 16384) = $expectedOption, 1, 0);
DECLARE @modules_preserved bit = IIF(OBJECT_ID(N'test.run', N'P') IS NOT NULL, 1, 0);
DECLARE @diagnostic nvarchar(2048) = CONCAT(N'Caught lifecycle rejection: error=', @error,
    N'; message=', @message, N'; state=', XACT_STATE(), N'; count=', @@TRANCOUNT,
    N'; XACT_ABORT=', @@OPTIONS & 16384, N'; expected=$expectedOption; preserved=', @preserved);
IF @@TRANCOUNT > 0 ROLLBACK;
IF @error <> 50000 OR @message <> N'$($guard.Message)' OR @preserved = 0
    THROW 51099, @diagnostic, 1;
IF @modules_preserved = 0
    THROW 51099, 'Caught lifecycle rejection removed framework objects.', 1;
"@
    }
}

foreach ($xactAbort in @('OFF', 'ON')) {
    $result = Invoke-InstallationSql @"
SET XACT_ABORT $xactAbort;
SELECT @@OPTIONS AS options, OBJECT_DEFINITION(OBJECT_ID(N'test.log')) AS definition
INTO #implicit_install_snapshot;
SET IMPLICIT_TRANSACTIONS ON;
GO
$installer
GO
DECLARE @after_count int = @@TRANCOUNT, @after_options int = @@OPTIONS;
SET IMPLICIT_TRANSACTIONS OFF;
IF @@TRANCOUNT > 0 ROLLBACK;
IF @after_count <> 0 OR NOT EXISTS (
    SELECT 1 FROM #implicit_install_snapshot WHERE @after_options = (options | 2)
        AND CONVERT(varbinary(max), definition) =
            CONVERT(varbinary(max), OBJECT_DEFINITION(OBJECT_ID(N'test.log'))))
    THROW 51099, 'Implicit-transaction installation rejection changed modules, options or transaction state.', 1;
PRINT 'PASS: implicit installation rejection preserved caller state.';
"@ -AllowGuardErrors
    if ($result -notmatch 'PASS: implicit installation rejection preserved caller state\.' -or
        [regex]::Matches($result, '(?m)^Msg 50000,').Count -ne 1) {
        throw 'The installer did not reject implicit transactions before deployment.'
    }
}
$null = Invoke-InstallationSql @"
SET QUOTED_IDENTIFIER OFF;
$installer
IF EXISTS (SELECT 1 FROM sys.sql_modules
    WHERE object_id IN (OBJECT_ID(N'test.log'), OBJECT_ID(N'test.run'),
        OBJECT_ID(N'test.format_message'), OBJECT_ID(N'test.test_procedures'))
        AND (uses_quoted_identifier = 0 OR uses_ansi_nulls = 0))
    THROW 51099, 'Installer module definitions did not inherit normalized SET options.', 1;
IF (@@OPTIONS & 256) <> 0
    THROW 51099, 'Scoped installer normalization changed caller QUOTED_IDENTIFIER.', 1;
"@

try {
    # Arrange
    $restoreFramework = $true
    $null = Invoke-InstallationSql @"
IF OBJECT_ID(N'test.error') IS NOT NULL OR OBJECT_ID(N'test.fail_no_error') IS NOT NULL
    THROW 51090, 'Legacy fixture collision; nothing was changed.', 1;
BEGIN TRY
    BEGIN TRAN;
    DROP PROCEDURE [test].[fail];
    EXEC(N'CREATE FUNCTION [test].[fail](@message nvarchar(max)) RETURNS int AS
        BEGIN RETURN test.throw_error(CONCAT(N''Unit-test fail: '', @message)); END;');
    EXEC(N'CREATE PROCEDURE [test].[fail_no_error] AS
        EXEC test.throw @message = N''Unit-test fail: <<No error>>'', @error_number = 70001;');
    EXEC(N'CREATE PROCEDURE [tests].[test.fail@fc_failure] AS THROW 51099, ''Old scalar test was not refreshed'', 1;');
    EXEC(N'CREATE PROCEDURE [tests].[test.fail_no_error@fc_no_error] AS THROW 51099, ''Old sentinel test was not refreshed'', 1;');
    EXEC test.vector N'[tests].[test.fail@fc_failure]', N'/* retained failure */';
    EXEC test.vector N'[tests].[test.fail@fc_failure]', N'/* retained failure */';
    EXEC test.vector N'[tests].[test.fail_no_error@fc_no_error]', N'/* retained failure */';
    EXEC test.vector N'[tests].[test.fail_no_error@fc_no_error]', N'/* retained failure */';
    EXEC(N'CREATE FUNCTION [test].[error]() RETURNS int AS BEGIN RETURN NULL; END;');
    COMMIT;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH;
"@
    $legacyOwned = $true

    # Act
    $null = Invoke-InstallationSql $installer

    # Assert
    $null = Invoke-InstallationSql @"
IF OBJECT_ID(N'test.error', N'FN') IS NOT NULL
    THROW 51099, 'Installation retained the retired legacy sentinel.', 1;
IF OBJECT_ID(N'test.fail', N'P') IS NULL
    THROW 51099, 'Installation did not retain the replacement procedure.', 1;
IF OBJECT_ID(N'test._fail', N'FN') IS NULL OR OBJECT_ID(N'test.fail', N'FN') IS NOT NULL
    OR OBJECT_ID(N'test.fail_no_error') IS NOT NULL
    THROW 51099, 'Installation did not migrate the failure-helper names.', 1;
IF OBJECT_ID(N'[tests].[test.fail@fc_failure]') IS NOT NULL
    OR OBJECT_ID(N'[tests].[test.fail_no_error@fc_no_error]') IS NOT NULL
    OR (SELECT COUNT(*) FROM test.test_vectors
        WHERE procedure_name = N'$testSchemaQuoted.[test._fail@fc_failure]'
            AND parameters = N'/* retained failure */') <> 2
    OR (SELECT COUNT(*) FROM test.test_vectors
        WHERE procedure_name = N'$testSchemaQuoted.[test.fail@fc_no_error]'
            AND parameters = N'/* retained failure */') <> 2
    THROW 51099, 'Installation did not migrate failure self-tests and duplicate registrations.', 1;
EXEC [tests].[test._fail@fc_failure];
EXEC [tests].[test.fail@fc_no_error];
EXEC test.clear_registrations N'$testSchemaQuoted.[test._fail@fc_failure]';
EXEC test.clear_registrations N'$testSchemaQuoted.[test.fail@fc_no_error]';
DROP PROCEDURE [tests].[test._fail@fc_failure];
DROP PROCEDURE [tests].[test.fail@fc_no_error];
"@

    # Arrange
    $fixtureResult = Invoke-InstallationSql @"
DECLARE @created bit = 0;
BEGIN TRY
    BEGIN TRAN;
    IF OBJECT_ID(N'test.test_dimension_values', N'U') IS NULL
    BEGIN
        CREATE TABLE test.test_dimension_values (
            procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
            parameter_name varchar(512) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
            value varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL
        );
        SET @created = 1;
    END;
    EXEC(N'CREATE SCHEMA [$schema] AUTHORIZATION dbo;');
    EXEC(N'CREATE PROC [$schema].[probe] @n int = 0 AS RETURN;');
    CREATE TABLE [$schema].[caller_data] (value int);
    INSERT [$schema].[caller_data] VALUES (42);
    EXEC test.set_registration_scope N'global';
    EXEC test.vector N'[$schema].[probe]', N'7';
    EXEC test.dimension N'[$schema].[probe]', N'@n', N'[8,9]';
    COMMIT;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH;
IF @created = 1 PRINT 'CREATED_DIMENSION_STORE';
"@
    $lifecycleOwned = $true
    $createdDimensionStore = $fixtureResult -match '(?m)^CREATED_DIMENSION_STORE\r?$'
    $restoreFramework = $true

    # Arrange: model an older deployment, including duplicate saved registrations.
    $null = Invoke-InstallationSql @"
BEGIN TRAN;
EXEC(N'CREATE PROC test.set_scope @scope nvarchar(max) AS RETURN;');
EXEC(N'CREATE PROC test.reset @test_name nvarchar(max) = NULL AS RETURN;');
EXEC(N'CREATE FUNCTION test.is_float_equals(@expected float, @actual float, @tolerance float)
    RETURNS bit AS BEGIN RETURN 0; END;');
EXEC(N'CREATE PROC [tests].[test.set_scope@fc_context] AS RETURN;');
EXEC(N'CREATE PROC test.assert_schema @message nvarchar(max),
    @expected_schema nvarchar(max), @actual_query nvarchar(max) AS RETURN;');
EXEC(N'CREATE PROC test.assert_query_schemas_equal @message nvarchar(max),
    @expected_query nvarchar(max), @actual_query nvarchar(max) AS RETURN;');
EXEC(N'CREATE PROC test.assert_schema_signature @message nvarchar(max),
    @expected_schema_signature nvarchar(max), @actual_query nvarchar(max) AS RETURN;');
EXEC(N'CREATE PROC [tests].[test.assert_query_schemas_equal] AS RETURN;');
EXEC(N'CREATE FUNCTION test.normalize_json(@value nvarchar(max)) RETURNS nvarchar(max) AS BEGIN RETURN @value; END;');
EXEC(N'CREATE FUNCTION test.normalize_number(@value nvarchar(max)) RETURNS nvarchar(max) AS BEGIN RETURN @value; END;');
EXEC(N'CREATE FUNCTION test.openjson_compare_value(@value nvarchar(max)) RETURNS bit AS BEGIN RETURN 1; END;');
EXEC(N'CREATE PROC [tests].[test.normalize_json@fc_normalization] AS RETURN;');
EXEC(N'CREATE PROC [tests].[test.normalize_json@fc_numbers] AS RETURN;');
EXEC(N'CREATE PROC [tests].[test.normalize_number@fc_numbers] AS RETURN;');
EXEC test.vector N'$testSchemaQuoted.[test.set_scope@fc_context]', N'/* retained */';
EXEC test.vector N'$testSchemaQuoted.[test.set_scope@fc_context]', N'/* retained */';
EXEC test.vector N'$testSchemaQuoted.[test.assert_query_schemas_equal]', N'/* retained */';
EXEC test.vector N'$testSchemaQuoted.[test.assert_query_schemas_equal]', N'/* retained */';
INSERT test.test_dimension_values VALUES
    ('$testSchemaQuoted.[test.set_scope@fc_context]', '@retained', '7'),
    ('$testSchemaQuoted.[test.set_scope@fc_context]', '@retained', '7');
COMMIT;
"@
    $upgradeOwned = $true

    # Act: a rejected upgrade must not migrate data or retire old names across GO.
    $legacyAssert = $callerAssert.Replace('IF @@TRANCOUNT > 0 ROLLBACK;', @"
IF OBJECT_ID(N'test.set_scope', N'P') IS NULL OR OBJECT_ID(N'test.reset', N'P') IS NULL
    OR OBJECT_ID(N'test.is_float_equals', N'FN') IS NULL
    OR OBJECT_ID(N'test.assert_schema', N'P') IS NULL OR OBJECT_ID(N'test.assert_query_schemas_equal', N'P') IS NULL
    OR OBJECT_ID(N'test.assert_schema_signature', N'P') IS NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.assert_query_schemas_equal]', N'P') IS NULL
    OR OBJECT_ID(N'test.normalize_json', N'FN') IS NULL
    OR OBJECT_ID(N'test.normalize_number', N'FN') IS NULL
    OR OBJECT_ID(N'test.openjson_compare_value', N'FN') IS NULL
    OR (SELECT COUNT(*) FROM test.test_vectors WHERE procedure_name = '$testSchemaQuoted.[test.assert_query_schemas_equal]') <> 2
    OR OBJECT_ID(N'$testSchemaQuoted.[test.set_scope@fc_context]', N'P') IS NULL
    OR (SELECT COUNT(*) FROM test.test_vectors WHERE procedure_name = '$testSchemaQuoted.[test.set_scope@fc_context]') <> 2
    OR (SELECT COUNT(*) FROM test.test_dimension_values WHERE procedure_name = '$testSchemaQuoted.[test.set_scope@fc_context]') <> 2
    SET @modules_preserved = 0;
IF @@TRANCOUNT > 0 ROLLBACK;
"@)
    foreach ($xactAbort in @('OFF', 'ON')) {
        $setup = $callerSetup.Replace('SET XACT_ABORT OFF;', "SET XACT_ABORT $xactAbort;")
        $result = Invoke-InstallationSql ($setup + "`n" + $installer + "`n" + $legacyAssert) -AllowGuardErrors

        # Assert
        if ($result -notmatch '(?m)^PASS: caller transaction preserved\.\r?$' -or
                [regex]::Matches($result, '(?m)^Msg 50000,').Count -ne 1) {
            throw "Rejected API upgrade changed old modules/registrations with XACT_ABORT $xactAbort."
        }
    }

    $upgradeAssertions = @"
IF OBJECT_ID(N'test.set_scope') IS NOT NULL OR OBJECT_ID(N'test.reset') IS NOT NULL
    OR OBJECT_ID(N'test.is_float_equals') IS NOT NULL
    OR OBJECT_ID(N'test.assert_schema') IS NOT NULL OR OBJECT_ID(N'test.assert_query_schemas_equal') IS NOT NULL
    OR OBJECT_ID(N'test.assert_schema_signature') IS NOT NULL
    OR OBJECT_ID(N'test.assert_signature', N'P') IS NULL
    OR OBJECT_ID(N'test.assert_schema_equals', N'P') IS NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.assert_query_schemas_equal]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.assert_schema_equals]', N'P') IS NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.set_scope@fc_context]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.set_registration_scope@fc_context]', N'P') IS NULL
    THROW 51099, 'API upgrade did not replace deprecated modules.', 1;
IF EXISTS (
    SELECT procedure_name, parameters, COUNT_BIG(*) FROM test.test_vectors GROUP BY procedure_name, parameters
    EXCEPT SELECT procedure_name, parameters, COUNT_BIG(*) FROM #expected_vectors GROUP BY procedure_name, parameters)
    OR EXISTS (
    SELECT procedure_name, parameters, COUNT_BIG(*) FROM #expected_vectors GROUP BY procedure_name, parameters
    EXCEPT SELECT procedure_name, parameters, COUNT_BIG(*) FROM test.test_vectors GROUP BY procedure_name, parameters)
    THROW 51099, 'API upgrade changed saved vector values or multiplicity.', 1;
IF EXISTS (
    SELECT procedure_name, parameter_name, value, COUNT_BIG(*) FROM test.test_dimension_values GROUP BY procedure_name, parameter_name, value
    EXCEPT SELECT procedure_name, parameter_name, value, COUNT_BIG(*) FROM #expected_dimensions GROUP BY procedure_name, parameter_name, value)
    OR EXISTS (
    SELECT procedure_name, parameter_name, value, COUNT_BIG(*) FROM #expected_dimensions GROUP BY procedure_name, parameter_name, value
    EXCEPT SELECT procedure_name, parameter_name, value, COUNT_BIG(*) FROM test.test_dimension_values GROUP BY procedure_name, parameter_name, value)
    THROW 51099, 'API upgrade changed saved dimension values or multiplicity.', 1;
"@
    # Act: independently check the live upgrade, then stranded-key recovery.
    $null = Invoke-InstallationSql @"
SELECT CASE WHEN procedure_name = '$testSchemaQuoted.[test.set_scope@fc_context]'
    THEN '$testSchemaQuoted.[test.set_registration_scope@fc_context]'
    WHEN procedure_name = '$testSchemaQuoted.[test.assert_query_schemas_equal]'
    THEN '$testSchemaQuoted.[test.assert_schema_equals]' ELSE procedure_name END AS procedure_name,
    parameters INTO #expected_vectors FROM test.test_vectors;
SELECT CASE WHEN procedure_name = '$testSchemaQuoted.[test.set_scope@fc_context]'
    THEN '$testSchemaQuoted.[test.set_registration_scope@fc_context]'
    WHEN procedure_name = '$testSchemaQuoted.[test.assert_query_schemas_equal]'
    THEN '$testSchemaQuoted.[test.assert_schema_equals]' ELSE procedure_name END AS procedure_name,
    parameter_name, value INTO #expected_dimensions FROM test.test_dimension_values;
GO
$installer
GO
$upgradeAssertions
GO
-- Exercise keys stranded by an older upgrade after the legacy procedures were removed.
UPDATE test.test_vectors SET procedure_name = CASE
    WHEN procedure_name = '$testSchemaQuoted.[test.set_registration_scope@fc_context]'
        THEN '$testSchemaQuoted.[test.set_scope@fc_context]'
    ELSE '$testSchemaQuoted.[test.assert_query_schemas_equal]' END
WHERE parameters = '/* retained */' AND procedure_name IN
    ('$testSchemaQuoted.[test.set_registration_scope@fc_context]', '$testSchemaQuoted.[test.assert_schema_equals]');
IF @@ROWCOUNT <> 4 THROW 51099, 'Orphan vector setup did not rewrite four saved rows.', 1;
UPDATE test.test_dimension_values SET procedure_name = '$testSchemaQuoted.[test.set_scope@fc_context]'
WHERE procedure_name = '$testSchemaQuoted.[test.set_registration_scope@fc_context]' AND parameter_name = '@retained';
IF @@ROWCOUNT <> 2 THROW 51099, 'Orphan dimension setup did not rewrite two saved rows.', 1;
GO
$installer
GO
$upgradeAssertions
"@

    # Arrange
    $null = Invoke-InstallationSql @"
DROP PROC [tests].[test.set_registration_scope@fc_context];
EXEC(N'CREATE PROC [tests].[test.set_scope@fc_context] AS RETURN;');
UPDATE test.test_vectors SET procedure_name = '$testSchemaQuoted.[test.set_scope@fc_context]'
    WHERE procedure_name = '$testSchemaQuoted.[test.set_registration_scope@fc_context]';
UPDATE test.test_dimension_values SET procedure_name = '$testSchemaQuoted.[test.set_scope@fc_context]'
    WHERE procedure_name = '$testSchemaQuoted.[test.set_registration_scope@fc_context]';
"@

    # Act
    $null = Invoke-InstallationSql (Get-Content -Raw (Join-Path $PSScriptRoot 'install-framework-coverage-tests.sql'))

    # Assert: native-only function names must not be bound while creating the module.
    $null = Invoke-InstallationSql @"
DECLARE @definition nvarchar(max) = OBJECT_DEFINITION(OBJECT_ID(N'$testSchemaQuoted.[test.set_registration_scope@fc_context]'));
IF @definition IS NULL THROW 51099, 'Scope self-test was not installed.', 1;
SET @definition = REPLACE(@definition, N'$testSchemaQuoted.[test.set_registration_scope@fc_context]',
    N'[$schema].[scope_compile_probe]');
SET @definition = REPLACE(@definition, N'SQL_VARIANT_PROPERTY', N'__ttest_unsupported_native_function');
EXEC sys.sp_executesql @definition;
DROP PROC [$schema].[scope_compile_probe];
"@

    # Assert
    $null = Invoke-InstallationSql @"
IF OBJECT_ID(N'$testSchemaQuoted.[test.set_scope@fc_context]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.set_registration_scope@fc_context]', N'P') IS NULL
    OR EXISTS (SELECT 1 FROM test.test_vectors WHERE procedure_name = '$testSchemaQuoted.[test.set_scope@fc_context]')
    OR EXISTS (SELECT 1 FROM test.test_dimension_values WHERE procedure_name = '$testSchemaQuoted.[test.set_scope@fc_context]')
    OR (SELECT COUNT(*) FROM test.test_vectors
        WHERE procedure_name = '$testSchemaQuoted.[test.set_registration_scope@fc_context]' AND parameters = '/* retained */') <> 2
    OR (SELECT COUNT(*) FROM test.test_dimension_values
        WHERE procedure_name = '$testSchemaQuoted.[test.set_registration_scope@fc_context]' AND parameter_name = '@retained' AND value = '7') <> 2
    THROW 51099, 'Optional package upgrade lost the scope self-test or saved registrations.', 1;
"@
    $null = Invoke-InstallationSql "ALTER TABLE test.test_dimension_values ADD [$annotationName] varchar(20) NULL;"
    $annotationOwned = $true
    $quotedInstaller = $installer.Replace("'", "''")
    $null = Invoke-InstallationSql @"
UPDATE test.test_dimension_values SET [$annotationName] = 'keep';
SELECT COUNT_BIG(*) AS row_count INTO #annotated_domain_count FROM test.test_dimension_values;
GO
$installer
GO
IF (SELECT COUNT_BIG(*) FROM test.test_dimension_values) <> (SELECT row_count FROM #annotated_domain_count)
    OR EXISTS (SELECT 1 FROM test.test_dimension_values WHERE [$annotationName] IS DISTINCT FROM 'keep')
    THROW 51099, 'Successful reinstall lost saved domain metadata.', 1;
ALTER TABLE test.test_dimension_values ADD CONSTRAINT [$annotationConstraint]
    CHECK (NOT (procedure_name LIKE '%replicate@install[_]%' AND value = 'N''a'''));
DECLARE @caught int = 0;
BEGIN TRY
    EXEC(N'$quotedInstaller');
END TRY
BEGIN CATCH
    SET @caught = ERROR_NUMBER();
END CATCH;
IF @caught <> 547 OR (SELECT COUNT_BIG(*) FROM test.test_dimension_values) <> (SELECT row_count FROM #annotated_domain_count)
    OR EXISTS (SELECT 1 FROM test.test_dimension_values WHERE [$annotationName] IS DISTINCT FROM 'keep')
    OR EXISTS (SELECT 1 FROM sys.procedures WHERE name LIKE 'replicate@install[_]%')
    THROW 51099, 'Failing reinstall lost metadata or leaked owned verification objects.', 1;
ALTER TABLE test.test_dimension_values DROP CONSTRAINT [$annotationConstraint];
ALTER TABLE test.test_dimension_values DROP COLUMN [$annotationName];
"@
    $annotationOwned = $false
    $null = Invoke-InstallationSql @"
EXEC(N'CREATE PROC test.set_scope @scope nvarchar(max) AS RETURN;');
EXEC(N'CREATE PROC test.reset AS RETURN;');
EXEC(N'CREATE FUNCTION test.is_float_equals(@expected float, @actual float, @tolerance float)
    RETURNS bit AS BEGIN RETURN 0; END;');
EXEC(N'CREATE PROC [tests].[test.set_scope@fc_context] AS RETURN;');
EXEC(N'CREATE PROC test.assert_schema AS RETURN;');
EXEC(N'CREATE PROC test.assert_query_schemas_equal AS RETURN;');
EXEC(N'CREATE PROC test.assert_schema_signature AS RETURN;');
EXEC(N'CREATE PROC [tests].[test.assert_query_schemas_equal] AS RETURN;');
EXEC(N'CREATE FUNCTION test.normalize_json(@value nvarchar(max)) RETURNS nvarchar(max) AS BEGIN RETURN @value; END;');
EXEC(N'CREATE FUNCTION test.normalize_number(@value nvarchar(max)) RETURNS nvarchar(max) AS BEGIN RETURN @value; END;');
EXEC(N'CREATE FUNCTION test.openjson_compare_value(@value nvarchar(max)) RETURNS bit AS BEGIN RETURN 1; END;');
EXEC(N'CREATE PROC [tests].[test.normalize_json@fc_normalization] AS RETURN;');
EXEC(N'CREATE PROC [tests].[test.normalize_json@fc_numbers] AS RETURN;');
EXEC(N'CREATE PROC [tests].[test.normalize_number@fc_numbers] AS RETURN;');
"@

    # Act
    $null = Invoke-InstallationSql @"
SELECT procedure_name, parameters INTO #saved_vectors FROM test.test_vectors;
SELECT procedure_name, parameter_name, value INTO #saved_dimensions FROM test.test_dimension_values;
$uninstaller
$uninstaller

-- Assert
IF EXISTS (
    SELECT 1 FROM sys.objects
    WHERE schema_id = SCHEMA_ID(N'test') AND type IN ('P', 'FN', 'V') AND name IN (
        N'throw', N'fail_no_error', N'assert_equals', N'assert_float_equals',
        N'assert_null', N'assert_not_null', N'assert_error', N'assert_resultset_equals',
        N'get_query_schema', N'assert_signature', N'assert_schema_signature', N'assert_schema_equals', N'log',
        N'assert_not_equals', N'assert_like', N'assert_object_exists', N'assert_object_does_not_exist',
        N'assert_empty_table', N'assert_equals_table', N'get_table_info',
        N'set_registration_scope', N'vector', N'dimension', N'clear_registrations', N'clear_all_registrations', N'run',
        N'throw_error', N'fail', N'_fail', N'format_message', N'is_json_equal', N'is_equal',
        N'is_equals', N'is_float_equal', N'is_null', N'is_not_null', N'test_procedures', N'test',
        N'set_scope', N'reset', N'is_float_equals', N'assert_schema', N'assert_query_schemas_equal',
        N'normalize_json', N'normalize_number', N'openjson_compare_value'))
    THROW 51099, 'Uninstall retained a public framework module.', 1;
IF OBJECT_ID(N'$testSchemaQuoted.[test.set_scope@fc_context]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.set_registration_scope@fc_context]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.assert_query_schemas_equal]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.assert_schema_equals]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.normalize_json@fc_normalization]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.normalize_json@fc_numbers]') IS NOT NULL
    OR OBJECT_ID(N'$testSchemaQuoted.[test.normalize_number@fc_numbers]') IS NOT NULL
    THROW 51099, 'Uninstall retained an old or new scope self-test.', 1;
IF OBJECT_ID(N'[$schema].[probe]', N'P') IS NULL OR SCHEMA_ID(N'tests') IS NULL
    OR SCHEMA_ID(N'test') IS NULL
    OR (SELECT COUNT(*) FROM [$schema].[caller_data] WHERE value = 42) <> 1
    THROW 51099, 'Uninstall removed a custom procedure, schema or caller data.', 1;
IF EXISTS (
    SELECT procedure_name, parameters, COUNT_BIG(*) FROM test.test_vectors GROUP BY procedure_name, parameters
    EXCEPT SELECT procedure_name, parameters, COUNT_BIG(*) FROM #saved_vectors GROUP BY procedure_name, parameters)
    OR EXISTS (
    SELECT procedure_name, parameters, COUNT_BIG(*) FROM #saved_vectors GROUP BY procedure_name, parameters
    EXCEPT SELECT procedure_name, parameters, COUNT_BIG(*) FROM test.test_vectors GROUP BY procedure_name, parameters)
    THROW 51099, 'Uninstall changed the vector registry multiset.', 1;
IF EXISTS (
    SELECT procedure_name, parameter_name, value, COUNT_BIG(*) FROM test.test_dimension_values GROUP BY procedure_name, parameter_name, value
    EXCEPT SELECT procedure_name, parameter_name, value, COUNT_BIG(*) FROM #saved_dimensions GROUP BY procedure_name, parameter_name, value)
    OR EXISTS (
    SELECT procedure_name, parameter_name, value, COUNT_BIG(*) FROM #saved_dimensions GROUP BY procedure_name, parameter_name, value
    EXCEPT SELECT procedure_name, parameter_name, value, COUNT_BIG(*) FROM test.test_dimension_values GROUP BY procedure_name, parameter_name, value)
    THROW 51099, 'Uninstall changed the dimension registry multiset.', 1;
PRINT 'PASS: repeated uninstall preserved user objects and both registries.';
"@
    Write-Output 'Installation checks passed: transaction guards, API/package upgrades, idempotent uninstall and registry/user-data preservation.'
}
finally {
    if ($annotationOwned) {
        $null = Invoke-InstallationSql @"
IF OBJECT_ID(N'test.[$annotationConstraint]', N'C') IS NOT NULL
    ALTER TABLE test.test_dimension_values DROP CONSTRAINT [$annotationConstraint];
IF COL_LENGTH(N'test.test_dimension_values', N'$annotationName') IS NOT NULL
    ALTER TABLE test.test_dimension_values DROP COLUMN [$annotationName];
"@
    }
    if ($upgradeOwned) {
        $null = Invoke-InstallationSql @"
DELETE test.test_vectors WHERE procedure_name IN
    ('$testSchemaQuoted.[test.set_scope@fc_context]', '$testSchemaQuoted.[test.set_registration_scope@fc_context]',
     '$testSchemaQuoted.[test.assert_query_schemas_equal]', '$testSchemaQuoted.[test.assert_schema_equals]');
DELETE test.test_dimension_values WHERE procedure_name IN
    ('$testSchemaQuoted.[test.set_scope@fc_context]', '$testSchemaQuoted.[test.set_registration_scope@fc_context]',
     '$testSchemaQuoted.[test.assert_query_schemas_equal]', '$testSchemaQuoted.[test.assert_schema_equals]');
"@
    }
    if ($restoreFramework) {
        $null = Invoke-InstallationSql $installer
    }
    if ($lifecycleOwned) {
        $dropDimensionStore = if ($createdDimensionStore) {
            'IF NOT EXISTS (SELECT 1 FROM test.test_dimension_values) DROP TABLE test.test_dimension_values;'
        } else { '' }
        $null = Invoke-InstallationSql @"
DELETE test.test_vectors WHERE procedure_name = N'[$schema].[probe]';
DELETE test.test_dimension_values WHERE procedure_name = N'[$schema].[probe]';
$dropDimensionStore
DROP PROC IF EXISTS [$schema].[scope_compile_probe];
DROP PROC [$schema].[probe];
DROP TABLE [$schema].[caller_data];
DROP SCHEMA [$schema];
"@
    }
    if ($legacyOwned) {
        $null = Invoke-InstallationSql 'DROP FUNCTION IF EXISTS [test].[error];'
    }
}
