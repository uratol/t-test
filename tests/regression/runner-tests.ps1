# SQL Server 2022 regression checks for schema/pattern selection and package runners.
# Requires Windows authentication and an existing dedicated database with T-TEST installed.
param(
    [Parameter(Mandatory)] [string] $Server,
    [Parameter(Mandatory)] [string] $Database
)
$ErrorActionPreference = 'Stop'

function Invoke-CheckSql([string] $Sql) {
    $file = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($file, $Sql)
        $output = & sqlcmd -S $Server -d $Database -E -C -l 10 -b -i $file 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw ($output | Select-Object -Last 20 | Out-String)
        }
    }
    finally {
        Remove-Item -LiteralPath $file
    }
}

function Sql-Literal([string] $Text) {
    return "N'" + $Text.Replace("'", "''") + "'"
}

$id = [guid]::NewGuid().ToString('N')
$schema = "runner_probe_$id"
$otherSchema = "runnerXprobeX$id"
$bracketSchema = "runner[$id"
$trapSchema = ".$id"
$failureSchema = "runner_failure_$id"
$catalog = "[tests].[sys.objects@runner_$id]"
$stdev = "[tests].[stdev@runner_$id]"
$other = "[tests].[stdev_extra@runner_$id]"
$owned = $false
$procedures = [ordered]@{
    $catalog = "AS INSERT #runner_script_audit VALUES ('catalog');"
    $stdev = "AS INSERT #runner_script_audit VALUES ('stdev');"
    $other = "AS INSERT #runner_script_audit VALUES ('other');"
    "[$schema].[sys.objects@a]" = "AS INSERT #runner_script_audit VALUES ('a');"
    "[$schema].[stdev@b]" = "AS INSERT #runner_script_audit VALUES ('b');"
    "[$schema].[literal%_]]quoted]" = "AS INSERT #runner_script_audit VALUES ('literal');"
    "[$schema].[vector@case]" = "@n int = 0 AS INSERT #runner_script_audit VALUES (CONCAT('v', @n));"
    "[$failureSchema].[lifecycle@failure]" = "AS BEGIN INSERT #runner_script_audit VALUES ('body_failure'); THROW 70001, 'Unit-test fail: lifecycle body failure', 1; END;"
    "[$failureSchema].[lifecycle@logger]" = @"
@message nvarchar(max) = NULL, @data nvarchar(max) = NULL,
@severity nvarchar(8) = N'debug',
@p1 sql_variant = NULL, @p2 sql_variant = NULL, @p3 sql_variant = NULL, @p4 sql_variant = NULL,
@p1_str nvarchar(max) = NULL, @p2_str nvarchar(max) = NULL,
@p3_str nvarchar(max) = NULL, @p4_str nvarchar(max) = NULL,
@proc_id int = NULL, @rowcount int = NULL
AS
BEGIN
    IF EXISTS (SELECT 1 FROM #runner_logger_control
        WHERE (mode = N'start' AND @message LIKE N'Start exec%')
            OR (mode = N'completed' AND @message LIKE N'Completed exec%'))
    BEGIN
        INSERT #runner_script_audit VALUES
            (CASE WHEN @message LIKE N'Start exec%' THEN N'logger_start' ELSE N'logger_completed' END);
        THROW 51064, 'lifecycle logger failure', 1;
    END;
END;
"@
    "[$otherSchema].[sys.objects@a]" = "AS INSERT #runner_script_audit VALUES ('wrong_schema');"
    "[$bracketSchema].[own]" = "AS INSERT #runner_script_audit VALUES ('bracket');"
    "[$trapSchema].[victim]" = "AS INSERT #runner_script_audit VALUES ('trap');"
}
$create = ($procedures.GetEnumerator() | ForEach-Object {
    'EXEC(' + (Sql-Literal "CREATE PROC $($_.Key) $($_.Value)") + ');'
}) -join "`n"
$cleanup = (($procedures.Keys | ForEach-Object {
    "DELETE FROM test.test_vectors WHERE procedure_name = $(Sql-Literal $_);"
    "IF OBJECT_ID(N'test.test_dimension_values', N'U') IS NOT NULL DELETE FROM test.test_dimension_values WHERE procedure_name = $(Sql-Literal $_);"
    "DROP PROC $_;"
}) -join "`n") + "`nDROP SCHEMA [$schema]; DROP SCHEMA [$otherSchema]; DROP SCHEMA [$bracketSchema]; DROP SCHEMA [$trapSchema]; DROP SCHEMA [$failureSchema];"
$catalogRun = Get-Content -Raw (Join-Path $PSScriptRoot '..\samples\catalog\run-compare-resultset-tests.sql')
$stdevRun = Get-Content -Raw (Join-Path $PSScriptRoot '..\samples\stdev\run-stdev-tests.sql')
$schemaScript = Get-Content -Raw (Join-Path $PSScriptRoot '..\samples\select-star\run-select-star-tests.sql')
# Test the runner's schema selection on native fixtures, not Fabric vector definitions.
$schemaCall = [regex]::Match($schemaScript, "EXEC test\.run @test_schemas = N'select_star';").Value
if (-not $schemaCall) { throw 'SELECT-star runner schema selection is missing.' }
$schemaRun = "EXEC test.set_registration_scope N'global';`n" + $schemaCall.Replace("N'select_star'", "N'$schema'")

function Assert-Selection([string] $Call, [string[]] $Expected, [int] $ErrorCode = 0) {
    $expectedRows = if ($Expected.Count) {
        'INSERT #runner_expected VALUES ' +
            (($Expected | ForEach-Object { '(' + (Sql-Literal $_) + ')' }) -join ',') + ';'
    } else { '' }
    Invoke-CheckSql @"
DECLARE @caught int = 0;

-- Arrange
CREATE TABLE #runner_script_audit (marker nvarchar(128));
CREATE TABLE #runner_expected (marker nvarchar(128));
$expectedRows

-- Act
BEGIN TRY
$Call
END TRY
BEGIN CATCH
    SET @caught = ERROR_NUMBER();
END CATCH;

-- Assert
IF @caught <> $ErrorCode
    THROW 51099, 'Runner selection raised an unexpected error.', 1;
IF EXISTS (
    SELECT marker, COUNT_BIG(*) FROM #runner_script_audit GROUP BY marker
    EXCEPT SELECT marker, COUNT_BIG(*) FROM #runner_expected GROUP BY marker)
    OR EXISTS (
    SELECT marker, COUNT_BIG(*) FROM #runner_expected GROUP BY marker
    EXCEPT SELECT marker, COUNT_BIG(*) FROM #runner_script_audit GROUP BY marker)
    THROW 51099, 'Runner selected the wrong procedures or invocation counts.', 1;
"@
}

function Assert-Lifecycle([string] $Call, [string[]] $Expected, [int] $ErrorCode = 0, [string] $ErrorPattern = '%') {
    $expectedRows = if ($Expected.Count) {
        'INSERT #runner_expected VALUES ' +
            (@(for ($i = 0; $i -lt $Expected.Count; $i++) {
                '(' + ($i + 1) + ',' + (Sql-Literal $Expected[$i]) + ')'
            }) -join ',') + ';'
    } else { '' }
    Invoke-CheckSql @"
DECLARE @caught int = 0, @message nvarchar(max);

-- Arrange
CREATE TABLE #runner_script_audit (sequence int IDENTITY, marker nvarchar(128));
CREATE TABLE #runner_expected (sequence int, marker nvarchar(128));
$expectedRows

-- Act
BEGIN TRY
$Call
END TRY
BEGIN CATCH
    SELECT @caught = ERROR_NUMBER(), @message = ERROR_MESSAGE();
END CATCH;

-- Assert
IF @caught <> $ErrorCode OR ($ErrorCode <> 0 AND (@message IS NULL OR @message NOT LIKE $(Sql-Literal $ErrorPattern)))
    THROW 51099, 'Lifecycle raised the wrong primary error.', 1;
IF EXISTS (SELECT sequence, marker FROM #runner_script_audit
    EXCEPT SELECT sequence, marker FROM #runner_expected)
    OR EXISTS (SELECT sequence, marker FROM #runner_expected
    EXCEPT SELECT sequence, marker FROM #runner_script_audit)
    THROW 51099, 'Lifecycle hooks ran in the wrong order or invocation count.', 1;
IF @@TRANCOUNT <> 0
    THROW 51099, 'Failed lifecycle hooks left a transaction open.', 1;
"@
}

try {
    Invoke-CheckSql @"
IF OBJECT_ID(N'test.run', N'P') IS NULL OR OBJECT_ID(N'test.test_procedures', N'V') IS NULL
    THROW 51090, 'Install the updated framework before running these checks.', 1;
IF SCHEMA_ID(N'$schema') IS NOT NULL OR SCHEMA_ID(N'$otherSchema') IS NOT NULL
    OR SCHEMA_ID(N'$bracketSchema') IS NOT NULL
    OR SCHEMA_ID(N'$trapSchema') IS NOT NULL
    OR SCHEMA_ID(N'$failureSchema') IS NOT NULL
    THROW 51090, 'Probe names already exist; nothing was changed.', 1;
BEGIN TRY
    BEGIN TRAN;
    EXEC(N'CREATE SCHEMA [$schema] AUTHORIZATION dbo;');
    EXEC(N'CREATE SCHEMA [$otherSchema] AUTHORIZATION dbo;');
    EXEC(N'CREATE SCHEMA [$bracketSchema] AUTHORIZATION dbo;');
    EXEC(N'CREATE SCHEMA [$trapSchema] AUTHORIZATION dbo;');
    EXEC(N'CREATE SCHEMA [$failureSchema] AUTHORIZATION dbo;');
    $create
    COMMIT;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH;
"@
    $owned = $true
    Assert-Selection $catalogRun @('catalog')
    Assert-Selection $stdevRun @('stdev')
    Assert-Selection $schemaRun @('a', 'b', 'literal', 'v0')
    Assert-Selection "EXEC test.run @test_names = N'[$schema].%';" @('a', 'b', 'literal', 'v0')
    Assert-Selection "EXEC test.run @test_names = N'[$bracketSchema].%';" @('bracket')
    Assert-Selection "EXEC test.run @test_schemas = N'$trapSchema,$bracketSchema', @exclude_test_names = N'[$bracketSchema].%';" @('trap')
    Assert-Selection "EXEC test.run @test_names = N'[$schema].[sys.objects@a]';" @('a')
    Assert-Selection "EXEC test.run @test_names = N'[$schema].[literal%_]]quoted]';" @('literal')
    Assert-Selection "EXEC test.run @test_schemas = N'$schema', @test_names = N'%@a';" @('a')
    Assert-Selection "EXEC test.run @test_names = N'[$schema].%@[ab]';" @('a', 'b')
    Assert-Selection "EXEC test.run @test_schemas = N'$schema', @tested_object_schemas = N'sys';" @('a')
    Assert-Selection "EXEC test.run @test_schemas = N'$schema', @exclude_tested_object_schemas = N'sys';" @('b', 'literal', 'v0')
    Assert-Selection "EXEC test.run @test_schemas = N'$schema', @exclude_test_names = N'[$schema].%';" @()
    Assert-Selection "EXEC test.run @test_schemas = N'$schema', @exclude_test_schemas = N'$schema';" @()
    Assert-Selection "EXEC test.run @test_schemas = N' $schema , $otherSchema ', @test_names = N'%@a';" @('a', 'wrong_schema')
    Assert-Selection "EXEC test.run @test_schemas = N'$schema', @exclude_test_names = N'[$schema].%@[ab]|[$schema].literal%';" @('v0')
    Assert-Selection "EXEC test.run @test_names = N'[$schema].%does_not_exist';" @() 50000
    Assert-Selection "EXEC test.run @test_names = N'[$schema].[%]';" @() 50000
    Assert-Selection "EXEC test.run @test_names = N'[$schema].[_]';" @() 50000
    Assert-Selection "EXEC test.run @test_schemas = N'$schema', @exclude_test_names = N'[$schema].[%]|[$schema].[_]';" @('a', 'b', 'literal', 'v0')
    Assert-Selection "EXEC test.run @test_names = N'';" @() 50000
    Assert-Selection "EXEC test.run @test_names = N'[$Database].[$schema].[sys.objects@a]';" @() 50000
    Assert-Selection "EXEC test.run @test_schemas = N'missing_$id';" @() 70000
    Assert-Selection "EXEC test.run @test_schemas = N' ';" @() 70000
    Assert-Selection "EXEC test.run @test_names = N'[$schema].[sys.objects@a]|[$schema].[sys.objects@a]';" @('a', 'a') 50000
    Assert-Selection "DECLARE @long nvarchar(max) = REPLICATE(CAST(N'missing,' AS nvarchar(max)), 40) + N'$schema'; EXEC test.run @test_schemas = @long;" @('a', 'b', 'literal', 'v0')
    Assert-Selection "DECLARE @long nvarchar(max) = REPLICATE(CAST(N'missing,' AS nvarchar(max)), 40) + N'sys'; EXEC test.run @test_schemas = N'$schema', @tested_object_schemas = @long;" @('a')
    Assert-Selection "EXEC test.run N'[$schema].%', N'[$schema].literal%', N'$schema,$otherSchema', N'$otherSchema', 1, N'INSERT #runner_script_audit VALUES (''callback'');', NULL, N'sys', N'missing';" @('callback', 'a')
    Assert-Selection "EXEC test.run N'[$schema].%', NULL, N'$schema', NULL, NULL, NULL, NULL, N'sys', N'sys';" @()

    Invoke-CheckSql @"
-- Arrange
EXEC test.set_registration_scope N'global';

-- Act
EXEC test.vector N'[$schema].[vector@case]', N'1';
EXEC test.vector N'[$schema].[vector@case]', N'2';

-- Assert
IF (SELECT COUNT(*) FROM test.test_vectors WHERE procedure_name = N'[$schema].[vector@case]') <> 2
    THROW 51099, 'Vector registration outside tests schema failed.', 1;
"@
    Assert-Selection "EXEC test.run @test_schemas = N'$schema', @test_names = N'%vector@case';" @('v1', 'v2')
    Assert-Selection $schemaRun @('a', 'b', 'literal', 'v1', 'v2')
    Invoke-CheckSql @"
-- Arrange
--N/A

-- Act
EXEC test.clear_registrations N'[$schema].[vector@case]';

-- Assert
IF EXISTS (SELECT 1 FROM test.test_vectors WHERE procedure_name = N'[$schema].[vector@case]')
    THROW 51099, 'Reset outside tests schema failed.', 1;
"@
    Assert-Selection @"
-- Arrange
CREATE TABLE #test_dimension_values (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameter_name varchar(512) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    value varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL
);
EXEC test.set_registration_scope N'session';
EXEC test.dimension N'[$schema].[vector@case]', N'@n', N'[3,4]';

-- Act
EXEC test.run @test_names = N'[$schema].[vector@case]';
EXEC test.clear_registrations N'[$schema].[vector@case]';
EXEC test.run @test_names = N'[$schema].[vector@case]';

-- Assert
IF EXISTS (SELECT 1 FROM #test_dimension_values)
    THROW 51099, 'Reset did not clear custom-schema dimensions.', 1;
"@ @('v3', 'v4', 'v0')
    $beforeAll = "INSERT #runner_script_audit VALUES ('before_all');"
    $beforeEach = "INSERT #runner_script_audit VALUES ('before_each');"
    $afterEach = "INSERT #runner_script_audit VALUES ('after_each');"
    $afterAll = "INSERT #runner_script_audit VALUES ('after_all');"
    $hookArguments = "@before_all_sql=$(Sql-Literal $beforeAll), @before_each_sql=$(Sql-Literal $beforeEach), @after_each_sql=$(Sql-Literal $afterEach), @after_all_sql=$(Sql-Literal $afterAll)"
    $staticTarget = "N'[$schema].[sys.objects@a]|[$schema].[stdev@b]'"
    $vectorTarget = "N'[$schema].[vector@case]'"
    $failureTarget = "N'[$failureSchema].[lifecycle@failure]'"
    Assert-Lifecycle "EXEC test.run @test_names=$staticTarget, $hookArguments;" `
        @('before_all','before_each','a','after_each','before_each','b','after_each','after_all')
    Assert-Lifecycle "EXEC test.run @test_names=$vectorTarget, @after_each_sql=$(Sql-Literal $afterEach), @after_all_sql=$(Sql-Literal $afterAll);" `
        @('v0','after_each','after_all')
    Assert-Lifecycle "EXEC test.run @test_schemas=N'$schema', @exclude_test_names=N'[$schema].%', $hookArguments;" @()
    Assert-Lifecycle "EXEC test.run @test_schemas=N'missing_$id', $hookArguments;" @() 70000
    Assert-Lifecycle @"
CREATE TABLE #test_vectors (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameters varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL);
CREATE TABLE #test_dimension_values (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameter_name varchar(512) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    value varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL);
EXEC test.set_registration_scope N'session';
EXEC test.vector $vectorTarget, N'1';
EXEC test.vector $vectorTarget, N'2';
EXEC test.dimension $vectorTarget, N'@n', N'[3,4]';
EXEC test.run @test_names=$vectorTarget,
    @before_all_sql=$(Sql-Literal ($beforeAll + " EXEC test.vector $vectorTarget, N'5';")),
    @before_each_sql=$(Sql-Literal $beforeEach),
    @after_each_sql=$(Sql-Literal $afterEach), @after_all_sql=$(Sql-Literal $afterAll);
"@ @('before_all','before_each','v1','after_each','before_each','v2','after_each',
        'before_each','v3','after_each','before_each','v4','after_each','after_all')

    $badBeforeAll = $beforeAll + " THROW 51060, 'lifecycle before_all failure', 1;"
    $badBeforeEach = $beforeEach + " BEGIN TRAN; THROW 51061, 'lifecycle before_each failure', 1;"
    $badAfterEach = $afterEach + " THROW 51062, 'lifecycle each cleanup failure', 1;"
    $badAfterAll = $afterAll + " THROW 51063, 'lifecycle all cleanup failure', 1;"
    Assert-Lifecycle "EXEC test.run @test_names=$vectorTarget, @before_all_sql=$(Sql-Literal $badBeforeAll), @after_each_sql=$(Sql-Literal $afterEach), @after_all_sql=$(Sql-Literal $afterAll);" `
        @('before_all','after_all') 51060 '%before_all failure%'
    Assert-Lifecycle "EXEC test.run @test_names=$vectorTarget, @before_all_sql=$(Sql-Literal $badBeforeAll), @after_all_sql=$(Sql-Literal $badAfterAll);" `
        @('before_all','after_all') 51060 '%before_all failure%'
    Assert-Lifecycle "EXEC test.run @test_names=$vectorTarget, @before_all_sql=$(Sql-Literal ($beforeAll + ' BEGIN TRAN; THROW 51060, ''lifecycle before_all failure'', 1;'));" `
        @('before_all') 51060 '%before_all failure%'
    Assert-Lifecycle "EXEC test.run @test_names=$vectorTarget, @before_each_sql=$(Sql-Literal $badBeforeEach), @after_each_sql=$(Sql-Literal $afterEach), @after_all_sql=$(Sql-Literal $afterAll);" `
        @('before_each','after_each','after_all') 51061 '%before_each failure%'
    Assert-Lifecycle "EXEC test.run @test_names=$vectorTarget, @before_each_sql=$(Sql-Literal $badBeforeEach), @after_each_sql=$(Sql-Literal $badAfterEach), @after_all_sql=$(Sql-Literal $badAfterAll);" `
        @('before_each','after_each','after_all') 51061 '%before_each failure%'
    $badSecondBeforeEach = $beforeEach + @"
 IF (SELECT COUNT(*) FROM #runner_script_audit WHERE marker = N'before_each') = 2
 BEGIN
     BEGIN TRAN;
     THROW 51061, 'lifecycle second before_each failure', 1;
 END;
"@
    Assert-Lifecycle "EXEC test.run @test_names=$staticTarget, @before_all_sql=$(Sql-Literal $beforeAll), @before_each_sql=$(Sql-Literal $badSecondBeforeEach), @after_each_sql=$(Sql-Literal $afterEach), @after_all_sql=$(Sql-Literal $afterAll);" `
        @('before_all','before_each','a','after_each','before_each','after_each','after_all') 51061 '%second before_each failure%'

    $loggerCaseSetup = @"
CREATE TABLE #test_vectors (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameters varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL);
CREATE TABLE #runner_logger_control (mode nvarchar(16));
EXEC test.set_registration_scope N'session';
EXEC test.vector $vectorTarget, N'1';
"@
    Assert-Lifecycle @"
$loggerCaseSetup
INSERT #runner_logger_control VALUES (N'start');
EXEC test.run @test_names=$vectorTarget, $hookArguments,
    @log_proc_name=N'[$failureSchema].[lifecycle@logger]';
"@ @('before_all','before_each','logger_start','after_each','after_all') 51064 '%lifecycle logger failure%'
    Assert-Lifecycle @"
$loggerCaseSetup
INSERT #runner_logger_control VALUES (N'completed');
EXEC test.run @test_names=$vectorTarget, $hookArguments,
    @log_proc_name=N'[$failureSchema].[lifecycle@logger]';
"@ @('before_all','before_each','v1','after_each','logger_completed','after_all') 51064 '%lifecycle logger failure%'
    Assert-Lifecycle "EXEC test.run @test_names=$vectorTarget, @after_each_sql=$(Sql-Literal $badAfterEach), @after_all_sql=$(Sql-Literal $afterAll);" `
        @('v0','after_each','after_all') 51062 '%each cleanup failure%'
    Assert-Lifecycle "EXEC test.run @test_names=$vectorTarget, @after_all_sql=$(Sql-Literal $badAfterAll);" `
        @('v0','after_all') 51063 '%all cleanup failure%'
    Assert-Lifecycle "EXEC test.run @test_names=N'[$failureSchema].[lifecycle@failure]|[$schema].[vector@case]', @max_failures=1, $hookArguments;" `
        @('before_all','before_each','body_failure','after_each','after_all') 70000 '%lifecycle body failure%'
    Assert-Lifecycle "EXEC test.run @test_names=$failureTarget, @after_each_sql=$(Sql-Literal $badAfterEach), @after_all_sql=$(Sql-Literal $badAfterAll);" `
        @('body_failure','after_each','after_all') 70000 '%lifecycle body failure%'
    Assert-Lifecycle "EXEC test.run @test_names=N'[$failureSchema].[lifecycle@failure]|[$schema].[vector@case]', @after_each_sql=$(Sql-Literal $badAfterEach), @after_all_sql=$(Sql-Literal $afterAll);" `
        @('body_failure','after_each','after_all') 70000 '%lifecycle body failure%'
    Assert-Lifecycle "EXEC test.run @test_names=N'[$schema].[vector@case]|[$schema].[vector@case]', @after_each_sql=$(Sql-Literal $afterEach), @after_all_sql=$(Sql-Literal $afterAll);" `
        @('v0','after_each','v0','after_each','after_all') 50000 '%Duplicate test result%'
    Write-Output 'Runner checks passed: selectors, registration/package compatibility and 19 ordered lifecycle scenarios with failure cleanup.'
}
finally {
    if ($owned) {
        Invoke-CheckSql $cleanup
    }
}
