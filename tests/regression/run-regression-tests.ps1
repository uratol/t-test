# SQL Server 2022+ local release check. Creates and drops only its two fresh owned databases.
# Requires sqlcmd, Windows authentication, and permission to create a database.
# Optional object coverage also requires event-session and server performance-state permissions.
param(
    [Parameter(Mandatory)] [string] $Server,
    [switch] $MutationChecks,
    [switch] $ObjectCoverage
)
$ErrorActionPreference = 'Stop'
$database = 'ttest_regression_' + [guid]::NewGuid().ToString('N')
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$owned = $false
$collationDatabase = $database + '_width'
$collationOwned = $false
$moduleConnection = $null
$coverageSession = 'ttest_coverage_' + [guid]::NewGuid().ToString('N')
$coverageOwned = $false
$inliningWasOn = $false

function Invoke-RegressionSql(
    [string] $Sql,
    [string] $Expected = '',
    [switch] $DuplicateErrors,
    [string] $TargetDatabase = $database
) {
    $file = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($file, $Sql)
        $arguments = @('-S', $Server, '-E', '-C', '-d', $TargetDatabase, '-l', '10', '-i', $file)
        if (-not $DuplicateErrors) { $arguments += '-b' }
        $output = & sqlcmd @arguments 2>&1
        $exitCode = $LASTEXITCODE
        $text = $output -join "`n"
        if ($exitCode -ne 0 -or
                ($DuplicateErrors -and ($text -match '(?m)^Msg (?!50000,)\d+,')) -or
                ($Expected -and $text -notmatch $Expected)) {
            throw ($output | Select-Object -Last 25 | Out-String)
        }
        if ($DuplicateErrors -and [regex]::Matches($text, '(?m)^Msg 50000,').Count -ne 2) {
            throw 'The framework suite did not emit exactly its two deliberate duplicate errors.'
        }
        return $text
    }
    finally { Remove-Item -LiteralPath $file }
}

function Read-Module([string] $Name) {
    $command = $moduleConnection.CreateCommand()
    $command.CommandText = 'SELECT OBJECT_DEFINITION(OBJECT_ID(@name));'
    $null = $command.Parameters.Add('@name', [System.Data.SqlDbType]::NVarChar, 128)
    $command.Parameters['@name'].Value = $Name
    try {
        $definition = $command.ExecuteScalar()
        if ($definition -isnot [string]) { throw "Missing mutation target: $Name" }
        # SQL Server stores ALTER definitions with a CREATE verb.
        return [regex]::Replace($definition.TrimStart(), '\ACREATE(?:\s+OR\s+ALTER)?\b', 'ALTER', 'IgnoreCase')
    }
    finally { $command.Dispose() }
}

function Write-Module([string] $Definition) {
    $command = $moduleConnection.CreateCommand()
    $command.CommandText = $Definition
    try { $null = $command.ExecuteNonQuery() }
    finally { $command.Dispose() }
}

try {
    $null = Invoke-RegressionSql -TargetDatabase master -Sql @"
IF CAST(SERVERPROPERTY('EngineEdition') AS int) NOT IN (2, 3, 4)
    OR CAST(SERVERPROPERTY('ProductMajorVersion') AS int) < 16
    THROW 51090, 'This local harness requires SQL Server 2022+.', 1;
IF DB_ID(N'$database') IS NOT NULL
    THROW 51090, 'Refusing to reuse an existing database.', 1;
CREATE DATABASE [$database];
"@
    $owned = $true
    Write-Output "Created isolated database: $database"
    $null = Invoke-RegressionSql (Get-Content -Raw (Join-Path $repo 'install.sql')) 'Installation and tests complete\.'
    & (Join-Path $PSScriptRoot 'installation-tests.ps1') -Server $Server -Database $database
    & (Join-Path $PSScriptRoot 'installation-cancellation-tests.ps1') -Server $Server -Database $database
    & (Join-Path $PSScriptRoot 'deployment-prerequisite-tests.ps1') -Server $Server -Database $database

    if ($ObjectCoverage) {
        $null = Invoke-RegressionSql @"
IF HAS_PERMS_BY_NAME(NULL, NULL, 'ALTER ANY EVENT SESSION') IS DISTINCT FROM 1
    OR HAS_PERMS_BY_NAME(NULL, NULL, 'VIEW SERVER PERFORMANCE STATE') IS DISTINCT FROM 1
    THROW 51090, 'Object coverage requires event-session and server performance-state permissions.', 1;
IF EXISTS (SELECT 1 FROM sys.server_event_sessions WHERE name = N'$coverageSession')
    THROW 51090, 'Refusing to reuse an existing coverage event session.', 1;
DECLARE @objects nvarchar(max);
SELECT @objects = STRING_AGG(CONVERT(nvarchar(max),
    N'object_id = (' + CONVERT(nvarchar(10), object_id) + N')'), N' OR ')
FROM sys.objects WHERE schema_id = SCHEMA_ID(N'test') AND type IN ('FN', 'P');
IF @objects IS NULL THROW 51090, 'No framework functions/procedures to measure.', 1;
DECLARE @create nvarchar(max) = N'CREATE EVENT SESSION [$coverageSession] ON SERVER
ADD EVENT sqlserver.module_start (
    SET collect_statement = (0)
    WHERE (source_database_id = (' + CONVERT(nvarchar(10), DB_ID()) + N') AND (' + @objects + N')))
-- Stable names avoid allocation-dependent object-ID hash collisions.
ADD TARGET package0.histogram (
    SET filtering_event_name = N''sqlserver.module_start'',
        source_type = (0), source = N''object_name'', slots = (16384))
WITH (MAX_MEMORY = 4096 KB, MAX_DISPATCH_LATENCY = 1 SECONDS, STARTUP_STATE = OFF);';
EXEC sys.sp_executesql @create;
"@
        $coverageOwned = $true
        Write-Output "Created database-filtered coverage session: $coverageSession"
        $settings = Invoke-RegressionSql @"
IF EXISTS (SELECT 1 FROM sys.database_scoped_configurations
    WHERE name = N'TSQL_SCALAR_UDF_INLINING' AND value = 1)
    PRINT 'UDF_INLINING: ON';
ELSE PRINT 'UDF_INLINING: OFF';
-- Inlined scalar functions do not emit module_start events.
ALTER DATABASE SCOPED CONFIGURATION SET TSQL_SCALAR_UDF_INLINING = OFF;
ALTER EVENT SESSION [$coverageSession] ON SERVER STATE = START;
"@ 'UDF_INLINING: (ON|OFF)'
        $inliningWasOn = $settings -match 'UDF_INLINING: ON'
    }

    foreach ($path in @(
        'tests\regression\install-framework-coverage-tests.sql',
        'tests\samples\catalog\install-compare-resultset-tests.sql',
        'tests\samples\stdev\install-stdev-tests.sql',
        'tests\samples\select-star\install-select-star-tests.sql'
    )) {
        $null = Invoke-RegressionSql (Get-Content -Raw (Join-Path $repo $path))
    }
    Write-Output 'PASS: four optional installers (SELECT-star definitions only).'
    & (Join-Path $PSScriptRoot 'select-star-package-tests.ps1') -Server $Server -Database $database
    $null = Invoke-RegressionSql (Get-Content -Raw (Join-Path $PSScriptRoot 'api-tests.sql')) `
        '(?s)Succeded: 3, failed: 0, errors: 0.*API_PASS:'
    Write-Output 'PASS: API signatures, named arguments and compatibility alias.'

    $assertions = Get-Content -Raw (Join-Path $PSScriptRoot 'assertion-tests.sql')
    $null = Invoke-RegressionSql $assertions 'ASSERTION_PASS: 190 cases'
    Write-Output 'PASS: 190 assertion contracts and probe cleanup.'
    $null = Invoke-RegressionSql -TargetDatabase master -Sql @"
IF DB_ID(N'$collationDatabase') IS NOT NULL
    THROW 51090, 'Refusing to reuse the width-collation database.', 1;
CREATE DATABASE [$collationDatabase] COLLATE Japanese_XJIS_100_CI_AS;
"@
    $collationOwned = $true
    Write-Output "Created width-collation database: $collationDatabase"
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase -Sql 'CREATE SCHEMA [Tests] AUTHORIZATION dbo;'
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase `
        -Sql (Get-Content -Raw (Join-Path $repo 'install.sql')) -Expected 'Installation and tests complete\.'
    & (Join-Path $PSScriptRoot 'installation-tests.ps1') -Server $Server -Database $collationDatabase
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase -Sql @'
CREATE TABLE test.test_dimension_values (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameter_name varchar(512) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    value varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL);
INSERT test.test_dimension_values VALUES
    ('[Tests].[replicate@dimensions]', '@number', '7'),
    ('[Tests].[replicate@dimensions]', '@number', '7');
'@
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase `
        -Sql (Get-Content -Raw (Join-Path $repo 'install.sql')) -Expected 'Installation and tests complete\.'
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase -Sql @'
IF (SELECT COUNT(*) FROM test.test_vectors WHERE procedure_name = '[Tests].[power@vectors]') <> 4
    OR (SELECT COUNT(*) FROM test.test_dimension_values
        WHERE procedure_name = '[Tests].[replicate@dimensions]' AND parameter_name = '@number' AND value = '7') <> 2
    OR (SELECT COUNT(*) FROM test.test_dimension_values) <> 2
    THROW 51090, 'Mixed-case reinstall duplicated vectors or changed saved domains.', 1;
EXEC test.clear_registrations N'[Tests].[replicate@dimensions]';
'@
    $frameworkInstaller = Get-Content -Raw (Join-Path $PSScriptRoot 'install-framework-coverage-tests.sql')
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase -Sql $frameworkInstaller
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase -Sql $frameworkInstaller
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase -Sql @'
IF (SELECT COUNT(*) FROM test.test_vectors) <> 10
    THROW 51090, 'Mixed-case framework reinstall duplicated standard vectors.', 1;
'@
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase -Sql $assertions -Expected 'ASSERTION_PASS: 190 cases'
    & (Join-Path $PSScriptRoot 'logger-tests.ps1') -Server $Server -Database $collationDatabase
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase `
        -Sql (Get-Content -Raw (Join-Path $PSScriptRoot 'api-tests.sql')) -Expected 'API_PASS:'
    $null = Invoke-RegressionSql -TargetDatabase $collationDatabase `
        -Sql (Get-Content -Raw (Join-Path $PSScriptRoot 'run-framework-coverage-tests.sql')) `
        -Expected 'PASSED\s+49\s+0\s+0' -DuplicateErrors
    $null = Invoke-RegressionSql -TargetDatabase master -Sql "DROP DATABASE [$collationDatabase];"
    $collationOwned = $false
    Write-Output "Dropped width-collation database: $collationDatabase"
    Write-Output 'PASS: 190 width-insensitive assertion contracts, mixed-case installation/reinstallation and framework checks.'
    & (Join-Path $PSScriptRoot 'logger-tests.ps1') -Server $Server -Database $database
    $null = Invoke-RegressionSql (Get-Content -Raw (Join-Path $PSScriptRoot 'run-framework-coverage-tests.sql')) `
        'PASSED\s+49\s+0\s+0' -DuplicateErrors
    Write-Output 'PASS: 49 framework scenario groups (33 positive procedures / 41 cases).'
    $null = Invoke-RegressionSql (Get-Content -Raw (Join-Path $PSScriptRoot 'vector-tests.sql')) 'PASSED\s+37\s+0'
    Write-Output 'PASS: 37 vector scenario groups.'
    $null = Invoke-RegressionSql (Get-Content -Raw (Join-Path $PSScriptRoot 'dimension-tests.sql')) 'PASSED\s+29\s+0'
    Write-Output 'PASS: 29 dimension scenario groups.'
    & (Join-Path $PSScriptRoot 'runner-tests.ps1') -Server $Server -Database $database
    $null = Invoke-RegressionSql @"
CREATE TABLE dbo.regression_constraint_parent (
    id int NOT NULL CONSTRAINT regression_parent_pk PRIMARY KEY);
CREATE TABLE dbo.regression_constraint_child (
    id int NOT NULL CONSTRAINT regression_child_pk PRIMARY KEY,
    parent_id int NOT NULL CONSTRAINT regression_child_fk REFERENCES dbo.regression_constraint_parent(id),
    value int NOT NULL CONSTRAINT regression_child_default DEFAULT (1),
    CONSTRAINT regression_child_check CHECK (value > 0));
INSERT dbo.regression_constraint_parent VALUES (1);
INSERT dbo.regression_constraint_child (id, parent_id) VALUES (1, 1);
IF (SELECT COUNT(*) FROM sys.key_constraints WHERE parent_object_id IN
        (OBJECT_ID(N'dbo.regression_constraint_parent'), OBJECT_ID(N'dbo.regression_constraint_child'))) <> 2
    OR (SELECT COUNT(*) FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'dbo.regression_constraint_child')) <> 1
    OR (SELECT COUNT(*) FROM sys.check_constraints WHERE parent_object_id = OBJECT_ID(N'dbo.regression_constraint_child')) <> 1
    OR (SELECT COUNT(*) FROM sys.default_constraints WHERE parent_object_id = OBJECT_ID(N'dbo.regression_constraint_child')) <> 1
    THROW 51091, 'Owned constraint catalog fixtures are incomplete.', 1;
"@
    $null = Invoke-RegressionSql (Get-Content -Raw (Join-Path $repo 'tests\samples\catalog\run-compare-resultset-tests.sql')) `
        'Succeded: 13, failed: 0, errors: 0'
    $null = Invoke-RegressionSql (Get-Content -Raw (Join-Path $repo 'tests\samples\stdev\run-stdev-tests.sql')) `
        'Succeded: 28, failed: 0, errors: 0'
    $null = Invoke-RegressionSql "EXEC test.run @test_schemas = N'tests';" `
        '72 procedures selected\. Planned cases: 80, executed cases: 80\. Succeded: 80, failed: 0, errors: 0'
    Write-Output 'PASS: catalog/STDEV samples and all 72 bundled procedures / 80 cases.'

    if ($ObjectCoverage) {
        $coverage = Invoke-RegressionSql @"
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
DECLARE @histogram xml, @missing nvarchar(max), @total int, @executed int;
SELECT @histogram = CONVERT(xml, target.target_data)
FROM sys.dm_xe_sessions session
JOIN sys.dm_xe_session_targets target ON target.event_session_address = session.address
WHERE session.name = N'$coverageSession' AND target.target_name = N'histogram';
IF @histogram IS NULL
    THROW 51091, 'The coverage histogram was not collected.', 1;
IF EXISTS (SELECT 1 FROM sys.dm_xe_sessions WHERE name = N'$coverageSession'
    AND (dropped_event_count > 0 OR dropped_buffer_count > 0))
    THROW 51091, 'Coverage events were lost; the measurement is incomplete.', 1;
IF @histogram.value('(/HistogramTarget/@truncated)[1]', 'int') <> 0
    THROW 51091, 'The coverage histogram was truncated.', 1;

DECLARE @coverage TABLE (name nvarchar(517), type char(2), calls bigint);
INSERT @coverage
SELECT QUOTENAME(SCHEMA_NAME(module.schema_id)) + N'.' + QUOTENAME(module.name),
    module.type, COALESCE(hit.calls, 0)
FROM sys.objects module
LEFT JOIN (
    SELECT slot.value('(value/text())[1]', 'nvarchar(128)') AS name,
        slot.value('@count', 'bigint') AS calls
    FROM @histogram.nodes('/HistogramTarget/Slot') slots(slot)
) hit ON DATALENGTH(hit.name) = DATALENGTH(module.name)
    AND CONVERT(varbinary(max), hit.name) = CONVERT(varbinary(max), module.name)
WHERE module.schema_id = SCHEMA_ID(N'test') AND module.type IN ('FN', 'P');

SELECT name, type, calls FROM @coverage ORDER BY type, name;
SELECT @total = COUNT(*), @executed = SUM(CASE WHEN calls > 0 THEN 1 ELSE 0 END),
    @missing = STRING_AGG(CASE WHEN calls = 0 THEN name END, N', ')
FROM @coverage;
PRINT CONCAT(N'FRAMEWORK_OBJECT_COVERAGE: ', @executed, N'/', @total,
    N' functions/procedures executed; not line/branch coverage.');
IF @missing IS NOT NULL
BEGIN
    SET @missing = N'Framework objects not observed (including possible histogram collisions): ' + @missing;
    THROW 51091, @missing, 1;
END;
"@ 'FRAMEWORK_OBJECT_COVERAGE: 34/34'
        Write-Output $coverage
        $null = Invoke-RegressionSql -TargetDatabase master -Sql "DROP EVENT SESSION [$coverageSession] ON SERVER;"
        $coverageOwned = $false
        Write-Output "Dropped coverage session: $coverageSession"
        $setting = if ($inliningWasOn) { 'ON' } else { 'OFF' }
        $null = Invoke-RegressionSql "ALTER DATABASE SCOPED CONFIGURATION SET TSQL_SCALAR_UDF_INLINING = $setting;"
    }

    if ($MutationChecks) {
        $builder = [System.Data.SqlClient.SqlConnectionStringBuilder]::new()
        $builder['Data Source'] = $Server
        $builder['Initial Catalog'] = $database
        $builder['Integrated Security'] = $true
        $builder['Encrypt'] = $true
        $builder['TrustServerCertificate'] = $true
        $builder['Connect Timeout'] = 10
        $moduleConnection = [System.Data.SqlClient.SqlConnection]::new($builder.ConnectionString)
        $moduleConnection.Open()
        $fixtureChecks = [regex]::Matches($assertions, '(?i)\bCREATE (?:TABLE|VIEW)\s+(#[A-Za-z0-9_]+|test\.[A-Za-z0-9_]+)') |
            ForEach-Object {
                $name = $_.Groups[1].Value
                if ($name.StartsWith('#')) { $name = "tempdb..$name" }
                "OBJECT_ID(N'$name') IS NOT NULL"
            }
        $fixtureChecks += 'OBJECT_ID(@width_qualified) IS NOT NULL'
        if (-not $fixtureChecks) { throw 'Assertion mutation cleanup checks have no fixtures.' }
        $mutationAssertions = @"
BEGIN TRY
$assertions
END TRY
BEGIN CATCH
    IF $($fixtureChecks -join "`n        OR ")
        THROW 51091, 'Assertion mutation leaked a fixture in the same session.', 1;
    THROW;
END CATCH;
"@
        foreach ($target in @(
            'test.assert_resultset_equals', 'test.get_query_schema',
            'test.assert_schema_signature', 'test.assert_query_schemas_equal', 'test.log',
            'test.assert_not_equals', 'test.assert_like', 'test.assert_object_exists',
            'test.assert_object_does_not_exist', 'test.assert_empty_table', 'test.assert_equals_table',
            'test.get_table_info', 'test.is_equals', 'test.clear_registrations',
            'test.clear_all_registrations', 'test.run'
        )) {
            $original = Read-Module $target
            $body = [regex]::Match($original, '(?im)^[ \t]*AS[ \t]*\r?$')
            if (-not $original.StartsWith('ALTER') -or -not $body.Success) {
                throw "Cannot safely locate procedure signature/body: $target"
            }
            $mutantBody = if ($target -eq 'test.is_equals') { "BEGIN RETURN 1; END;" } else { 'RETURN;' }
            $mutant = $original.Substring(0, $body.Index) + "AS`n$mutantBody"
            try {
                Write-Module $mutant
                if (-not [string]::Equals((Read-Module $target), $mutant, [StringComparison]::Ordinal)) {
                    throw "Mutation was not applied: $target"
                }
                $killed = $false
                try {
                    if ($target -eq 'test.log') {
                        & (Join-Path $PSScriptRoot 'logger-tests.ps1') -Server $Server -Database $database | Out-Null
                    } elseif ($target -in @('test.is_equals', 'test.clear_registrations', 'test.clear_all_registrations', 'test.run')) {
                        $null = Invoke-RegressionSql (Get-Content -Raw (Join-Path $PSScriptRoot 'api-tests.sql')) 'API_PASS:'
                    } else {
                        $null = Invoke-RegressionSql $mutationAssertions 'ASSERTION_PASS: 190 cases'
                    }
                }
                catch {
                    if ($_.Exception.Message -notmatch "Assertion case failed:|Logger case '|Equality compatibility alias changed behavior|API check failed:") { throw }
                    $killed = $true
                }
                if (-not $killed) { throw "Undetected return-only mutation: $target" }
                Write-Output "MUTANT_KILLED: $target"
            }
            finally {
                Write-Module $original
                if (-not [string]::Equals((Read-Module $target), $original, [StringComparison]::Ordinal)) {
                    throw "Original signature/body was not restored: $target"
                }
            }
        }
        $null = Invoke-RegressionSql $assertions 'ASSERTION_PASS: 190 cases'
        & (Join-Path $PSScriptRoot 'logger-tests.ps1') -Server $Server -Database $database | Out-Null
        $null = Invoke-RegressionSql (Get-Content -Raw (Join-Path $PSScriptRoot 'api-tests.sql')) 'API_PASS:'
        Write-Output 'PASS: 16/16 selected mutants detected; original modules restored and rechecked.'
    }
}
finally {
    if ($null -ne $moduleConnection) { $moduleConnection.Dispose() }
    [System.Data.SqlClient.SqlConnection]::ClearAllPools()
    try {
        if ($coverageOwned) {
            $null = Invoke-RegressionSql -TargetDatabase master -Sql @"
IF EXISTS (SELECT 1 FROM sys.server_event_sessions WHERE name = N'$coverageSession')
    DROP EVENT SESSION [$coverageSession] ON SERVER;
"@
            Write-Output "Dropped coverage session: $coverageSession"
        }
    }
    finally {
        try {
            if ($collationOwned) {
                $null = Invoke-RegressionSql -TargetDatabase master -Sql "DROP DATABASE [$collationDatabase];"
                Write-Output "Dropped width-collation database: $collationDatabase"
            }
        }
        finally {
            if ($owned) {
                $null = Invoke-RegressionSql -TargetDatabase master -Sql "DROP DATABASE [$database];"
                Write-Output "Dropped isolated database: $database"
            }
        }
    }
}
Write-Output 'LOCAL_REGRESSION_PASS: SQL Server checks passed; Fabric execution and line/branch coverage are not measured.'
