# SQL Server 2022 regression checks for schema/pattern selection and package runners.
# Requires Windows authentication and an existing dedicated database with T-TEST installed.
param(
    [Parameter(Mandatory)] [string] $Server,
    [Parameter(Mandatory)] [string] $Database
)
$ErrorActionPreference = 'Stop'

function Invoke-CheckSql([string] $Sql, [string] $Expected = '', [int] $ExpectedError = 0,
    [string] $ExpectedSource = '', [switch] $ContinueOnError) {
    $file = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($file, $Sql)
        $sqlcmdArguments = @('-S', $Server, '-d', $Database, '-E', '-C', '-l', '10')
        if (-not $ContinueOnError) { $sqlcmdArguments += '-b' }
        $sqlcmdArguments += @('-i', $file)
        $output = & sqlcmd @sqlcmdArguments 2>&1
        $text = $output -join "`n"
        $wrongExit = if ($ExpectedError) {
            (-not $ContinueOnError -and $LASTEXITCODE -eq 0) -or $text -notmatch "(?m)^Msg $ExpectedError," -or
                $text -match "(?m)^Msg (?!$ExpectedError,)\d+,"
        } else { $LASTEXITCODE -ne 0 }
        $completions = [regex]::Matches($text, 'Completed exec source=(static|explicit|dimension)\b')
        $wrongSource = $ExpectedSource -and ($completions.Count -ne 1 -or
            $completions[0].Groups[1].Value -ne $ExpectedSource)
        if ($wrongExit -or $wrongSource -or ($Expected -and $text -notmatch $Expected)) {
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

function Read-RecipeSql([string] $Markdown, [string] $Heading) {
    $section = [regex]::Match($Markdown,
        '(?ms)^## ' + [regex]::Escape($Heading) + '\r?\n(.*?)(?=^## |\z)').Groups[1].Value
    $sql = [regex]::Match($section, '(?ms)^```sql\r?\n(.*?)^```').Groups[1].Value
    if (-not $sql) { throw "Complete SQL recipe is missing: $Heading" }
    return $sql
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
    "[$failureSchema].[classification@case]" = "AS RETURN;"
    "[$failureSchema].[log]" = "AS RETURN;"
    "[$failureSchema].[$failureSchema.DimCustomer@email_is_valid]" = "AS RETURN;"
    "[$failureSchema].[$failureSchema.DimCustomer@name_is_unique]" = "AS RETURN;"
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
}) -join "`n") + "`nDROP TABLE IF EXISTS [$failureSchema].[DimCustomer]; DROP SCHEMA [$schema]; DROP SCHEMA [$otherSchema]; DROP SCHEMA [$bracketSchema]; DROP SCHEMA [$trapSchema]; DROP SCHEMA [$failureSchema];"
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
    Assert-Lifecycle "EXEC test.run @test_names=N'[$schema].[missing@case]', $hookArguments;" `
        @('before_all','before_each','after_each','after_all') 50000 '%Test name cannot be NULL%'
    foreach ($xactAbort in @('OFF', 'ON')) {
        Invoke-CheckSql @"
CREATE TABLE #runner_caller_write (value int);
SET XACT_ABORT $xactAbort;
DECLARE @original_abort int = @@OPTIONS & 16384, @caught int = 0;
BEGIN TRAN;
INSERT #runner_caller_write VALUES (42);
BEGIN TRY
    EXEC test.run @test_names=N'[tests].[test.assert_null]';
END TRY
BEGIN CATCH
    SET @caught = ERROR_NUMBER();
END CATCH;
DECLARE @preserved bit = IIF(@caught = 70000 AND XACT_STATE() = 1 AND @@TRANCOUNT = 1
    AND (@@OPTIONS & 16384) = @original_abort
    AND EXISTS (SELECT 1 FROM #runner_caller_write WHERE value = 42), 1, 0);
IF @preserved = 1 COMMIT;
ELSE IF @@TRANCOUNT > 0 ROLLBACK;
IF @preserved = 0 THROW 51099, 'Runner transaction guard damaged the caller write or session options.', 1;
IF NOT EXISTS (SELECT 1 FROM #runner_caller_write WHERE value = 42)
    THROW 51099, 'Caller write was not committable after runner rejection.', 1;
"@
    }
    $loggerDocs = Get-Content -Raw (Join-Path $PSScriptRoot '..\..\docs\runner-recipes.md')
    $loggerRecipe = Read-RecipeSql $loggerDocs 'Replace the logger'
    Invoke-CheckSql ($loggerRecipe.Replace('test_output', $failureSchema)) `
        '(?s)Start exec source=explicit.*Completed exec source=explicit.*Succeded: 4, failed: 0, errors: 0.*Succeded: 1, failed: 0, errors: 0'
    Write-Output 'PASS: complete custom-logger documentation example.'
    foreach ($language in @('us_english', 'French')) {
        foreach ($source in @('static', 'vector', 'dimension')) {
            foreach ($mode in @('fail', 'conversion')) {
                $registration = switch ($source) {
                    'static' { '' }
                    'vector' { "EXEC test.vector @test_name=@target, @arguments_sql=N'N''$mode''';" }
                    'dimension' { "EXEC test.dimension @target, N'@mode', N'[`"$mode`"]';" }
                }
                $expected = if ($mode -eq 'fail') {
                    '(?s)Assertion failed: localized assertion.*Succeded: 0, failed: 1, errors: 0'
                } else {
                    '(?s)Unexpected exception: .*prefix Unit-test fail: ordinary conversion.*Succeded: 0, failed: 0, errors: 1'
                }
                $target = "[$failureSchema].[classification@case]"
                $defaultMode = if ($source -eq 'static') { $mode } else { 'unregistered' }
                $completionSource = if ($source -eq 'vector') { 'explicit' }
                    elseif ($source -eq 'dimension') { 'dimension' } else { '' }
                $classificationSql = @"
-- Arrange
CREATE TABLE #test_vectors (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameters varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL);
CREATE TABLE #test_dimension_values (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameter_name varchar(512) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    value varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL);
EXEC test.set_registration_scope N'session';
DECLARE @target nvarchar(517) = $(Sql-Literal $target), @caught int = 0;
EXEC(N'ALTER PROC $target @mode nvarchar(16) = N''$defaultMode'' AS
BEGIN
    DECLARE @value int;
    IF @mode = N''fail'' SET @value = test._fail(N''localized assertion'');
    ELSE IF @mode = N''conversion'' SET @value = CONVERT(int, N''prefix Unit-test fail: ordinary conversion'');
END;');
$registration
SET LANGUAGE $language;

-- Act
BEGIN TRY
    EXEC test.run @test_names=@target;
END TRY
BEGIN CATCH
    SET @caught = ERROR_NUMBER();
END CATCH;

-- Assert
IF @caught <> 70000
    THROW 51099, 'Localized classification did not fail the run.', 1;
"@
                Invoke-CheckSql $classificationSql $expected 0 $completionSource
                if ($source -ne 'static' -and $language -eq 'us_english' -and $mode -eq 'fail') {
                    Invoke-CheckSql ($classificationSql.Replace($registration, '')) `
                        'Localized classification did not fail the run.' 51099
                }
            }
        }
    }
    Write-Output 'PASS: assertion/error classification in two languages across static, vector and dimension calls.'

    Invoke-CheckSql @"
EXEC(N'ALTER PROC [$failureSchema].[classification@case] AS
    EXEC test.assert_like N''Status'', N''%404%'', N''200 OK'';');
DECLARE @caught int = 0;
BEGIN TRY
    EXEC test.run @test_names=N'[$failureSchema].[classification@case]';
END TRY
BEGIN CATCH
    SET @caught = ERROR_NUMBER();
END CATCH;
IF @caught <> 70000 THROW 51099, 'The percent-pattern assertion did not fail.', 1;
"@ '(?m)^ERROR: \[FAIL\][^\r\n]*LIKE pattern <%404%>'
    Write-Output 'PASS: static failure log preserves unsupplied percent placeholders.'

    $sessionName = "abs@session_$id"
    $sessionRecipe = (Read-RecipeSql $loggerDocs 'Choose global or session registrations').Replace(
        'abs@recipe_session', $sessionName)
    $sessionSnapshot = 'SELECT procedure_name, parameters INTO #recipe_global_vectors FROM test.test_vectors;'
    $sessionChecks = @"
IF CONVERT(nvarchar(4000), SESSION_CONTEXT(N'ttest:vectors:scope')) IS DISTINCT FROM N'global'
    OR OBJECT_ID(N'tempdb..#test_vectors') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#test_dimension_values') IS NOT NULL
    OR OBJECT_ID(N'[tests].[$sessionName]') IS NOT NULL
    THROW 51099, 'Session recipe did not restore scope and remove owned objects.', 1;
IF EXISTS (
    SELECT procedure_name, parameters, COUNT_BIG(*) FROM test.test_vectors GROUP BY procedure_name, parameters
    EXCEPT SELECT procedure_name, parameters, COUNT_BIG(*) FROM #recipe_global_vectors GROUP BY procedure_name, parameters)
    OR EXISTS (
    SELECT procedure_name, parameters, COUNT_BIG(*) FROM #recipe_global_vectors GROUP BY procedure_name, parameters
    EXCEPT SELECT procedure_name, parameters, COUNT_BIG(*) FROM test.test_vectors GROUP BY procedure_name, parameters)
    THROW 51099, 'Session recipe changed global registrations.', 1;
"@
    Invoke-CheckSql ($sessionSnapshot + "`n" + $sessionRecipe + "`n" + $sessionChecks) `
        'Succeded: 5, failed: 0, errors: 0'
    $sessionFailure = $sessionRecipe.Replace('SET @actual = ABS(@input);', 'SET @actual = 0;').Replace(
        '    THROW;', $sessionChecks + "`n    PRINT 'SESSION_FAILURE_CLEANUP_PASS';`n    THROW;")
    Invoke-CheckSql ($sessionSnapshot + "`n" + $sessionFailure) 'SESSION_FAILURE_CLEANUP_PASS' 70000
    Write-Output 'PASS: session documentation recipe, five cases and failure cleanup without global changes.'

    $hookSchema = "hook_fixture_$id"
    $hookName = "fixture@hooks_$id"
    $hookRecipe = (Read-RecipeSql $loggerDocs 'Own a fixture with setup and cleanup hooks').Replace(
        'runner_fixture', $hookSchema).Replace('fixture@recipe_hooks', $hookName)
    Invoke-CheckSql ($hookRecipe + @"

IF SCHEMA_ID(N'$hookSchema') IS NOT NULL OR OBJECT_ID(N'[tests].[$hookName]') IS NOT NULL
    THROW 51099, 'Hook recipe leaked its owned schema or procedure.', 1;
"@) 'Succeded: 1, failed: 0, errors: 0'
    Invoke-CheckSql ($hookRecipe.Replace('UPPER(value)', 'value')) 'Uppercase case input' 70000
    Write-Output 'PASS: fixture documentation recipe including partial setup failure and cleanup.'

    Invoke-CheckSql @"
CREATE TABLE #recipe_collision (value int);
EXEC(N'CREATE PROC [tests].[$sessionName] AS INSERT #recipe_collision VALUES (1);');
SELECT OBJECT_DEFINITION(OBJECT_ID(N'[tests].[$sessionName]')) AS definition INTO #recipe_definition;
GO
$sessionRecipe
GO
IF OBJECT_ID(N'[tests].[$sessionName]', N'P') IS NULL OR EXISTS (SELECT 1 FROM #recipe_collision)
    OR CONVERT(varbinary(max), OBJECT_DEFINITION(OBJECT_ID(N'[tests].[$sessionName]')))
        IS DISTINCT FROM (SELECT CONVERT(varbinary(max), definition) FROM #recipe_definition)
    THROW 51099, 'Session collision changed or executed the caller procedure.', 1;
DROP PROC [tests].[$sessionName];
PRINT 'SESSION_COLLISION_PRESERVED';
"@ 'SESSION_COLLISION_PRESERVED' 51090 -ContinueOnError
    Invoke-CheckSql @"
EXEC(N'CREATE SCHEMA [$hookSchema] AUTHORIZATION dbo;');
CREATE TABLE [$hookSchema].Cases (value varchar(20));
INSERT [$hookSchema].Cases VALUES ('keep');
EXEC(N'CREATE PROC [tests].[$hookName] AS RETURN;');
SELECT OBJECT_DEFINITION(OBJECT_ID(N'[tests].[$hookName]')) AS definition INTO #recipe_definition;
GO
$hookRecipe
GO
IF OBJECT_ID(N'[$hookSchema].Cases', N'U') IS NULL
    OR (SELECT COUNT(*) FROM [$hookSchema].Cases WHERE value = 'keep') <> 1
    OR CONVERT(varbinary(max), OBJECT_DEFINITION(OBJECT_ID(N'[tests].[$hookName]')))
        IS DISTINCT FROM (SELECT CONVERT(varbinary(max), definition) FROM #recipe_definition)
    THROW 51099, 'Hook collision changed caller objects.', 1;
DROP PROC [tests].[$hookName];
DROP TABLE [$hookSchema].Cases;
DROP SCHEMA [$hookSchema];
PRINT 'HOOK_COLLISION_PRESERVED';
"@ 'HOOK_COLLISION_PRESERVED' 51090 -ContinueOnError

    $starGuardSchema = "star_guard_$id"
    $starGuard = (Get-Content -Raw (Join-Path $PSScriptRoot '..\samples\select-star\run-select-star-tests.sql')).Replace(
        'select_star', $starGuardSchema)
    Invoke-CheckSql @"
EXEC(N'CREATE SCHEMA [$starGuardSchema] AUTHORIZATION dbo;');
EXEC(N'CREATE PROC [$starGuardSchema].[test] AS RETURN;');
EXEC test.vector N'[$starGuardSchema].[test]', N'11';
GO
$starGuard
GO
IF (SELECT COUNT(*) FROM test.test_vectors WHERE procedure_name = '[$starGuardSchema].[test]' AND parameters = '11') <> 1
    THROW 51099, 'Rejected SELECT-star runner changed saved registrations.', 1;
EXEC test.clear_registrations N'[$starGuardSchema].[test]';
DROP PROC [$starGuardSchema].[test];
DROP SCHEMA [$starGuardSchema];
PRINT 'STAR_COLLISION_PRESERVED';
"@ 'STAR_COLLISION_PRESERVED' 51090 -ContinueOnError
    foreach ($suite in @('vector-tests.sql', 'dimension-tests.sql')) {
        $registryGuard = Get-Content -Raw (Join-Path $PSScriptRoot $suite)
        Invoke-CheckSql @"
ALTER TABLE test.test_vectors ADD regression_annotation varchar(20) NULL;
GO
UPDATE test.test_vectors SET regression_annotation = 'keep';
GO
$registryGuard
GO
IF EXISTS (SELECT 1 FROM test.test_vectors WHERE regression_annotation IS DISTINCT FROM 'keep')
    THROW 51099, 'Rejected regression suite lost registry metadata.', 1;
ALTER TABLE test.test_vectors DROP COLUMN regression_annotation;
PRINT 'REGISTRY_METADATA_PRESERVED';
"@ 'REGISTRY_METADATA_PRESERVED' 51090 -ContinueOnError
    }
    $coverageGuard = Get-Content -Raw (Join-Path $PSScriptRoot 'run-framework-coverage-tests.sql')
    Invoke-CheckSql @"
CREATE TABLE #coverage_collision (value int);
EXEC(N'CREATE PROC [tests].[test.run@fc_fixture_missing] AS INSERT #coverage_collision VALUES (1);');
GO
$coverageGuard
GO
IF OBJECT_ID(N'[tests].[test.run@fc_fixture_missing]', N'P') IS NULL
    OR EXISTS (SELECT 1 FROM #coverage_collision)
    THROW 51099, 'Coverage missing-selector collision executed or dropped caller code.', 1;
DROP PROC [tests].[test.run@fc_fixture_missing];
PRINT 'COVERAGE_COLLISION_PRESERVED';
"@ 'COVERAGE_COLLISION_PRESERVED' 51090 -ContinueOnError
    Write-Output 'PASS: continued-client collisions preserve caller fixtures, registrations and extended metadata.'
    $missingResetGuard = $starGuard.Replace("N'test.clear_registrations'", "N'test.[missing_reset_$id]'")
    Invoke-CheckSql @"
EXEC(N'CREATE SCHEMA [$starGuardSchema] AUTHORIZATION dbo;');
EXEC(N'CREATE PROC [$starGuardSchema].[test] AS RETURN;');
EXEC(N'CREATE PROC [$starGuardSchema].[test_data] AS RETURN;');
EXEC test.vector N'[$starGuardSchema].[test]', N'11';
EXEC test.vector N'[$starGuardSchema].[test_data]', N'22';
GO
$missingResetGuard
GO
IF (SELECT COUNT(*) FROM test.test_vectors WHERE procedure_name IN
    ('[$starGuardSchema].[test]', '[$starGuardSchema].[test_data]')) <> 2
    OR NOT EXISTS (SELECT 1 FROM test.test_vectors WHERE procedure_name = '[$starGuardSchema].[test]' AND parameters = '11')
    OR NOT EXISTS (SELECT 1 FROM test.test_vectors WHERE procedure_name = '[$starGuardSchema].[test_data]' AND parameters = '22')
    THROW 51099, 'Unavailable reset API changed saved SELECT-star vectors.', 1;
EXEC test.clear_registrations N'[$starGuardSchema].[test]';
EXEC test.clear_registrations N'[$starGuardSchema].[test_data]';
DROP PROC [$starGuardSchema].[test], [$starGuardSchema].[test_data];
DROP SCHEMA [$starGuardSchema];
PRINT 'MISSING_RESET_PRESERVED';
"@ 'MISSING_RESET_PRESERVED' 51090 -ContinueOnError

    $domainDocs = (Get-Content -Raw (Join-Path $PSScriptRoot '..\..\docs\domain-validation-recipes.md')).Replace(
        'dbo.DimCustomer', "$failureSchema.DimCustomer").Replace('[tests].', "[$failureSchema].")
    $domainSetup = @"
CREATE TABLE [$failureSchema].[DimCustomer] (CustomerID int NOT NULL, CustomerName varchar(100), Email varchar(254));
INSERT [$failureSchema].[DimCustomer] VALUES
    (1,'Customer A','customer.a@example.com'), (2,'Customer B','customer.b@example.com'), (3,'Customer C','customer.c@example.com');
"@
    Invoke-CheckSql $domainSetup
    Invoke-CheckSql (Read-RecipeSql $domainDocs 'Prepare the demo table') 'Customer A'
    $domainDemo = (Get-Content -Raw (Join-Path $PSScriptRoot '..\samples\domain\run-domain-demo.sql')).Replace(
        'dbo.DimCustomer', "$failureSchema.DimCustomer").Replace('[tests].', "[$failureSchema].")
    Invoke-CheckSql @"
SELECT COUNT(*) AS rows_before INTO #domain_collision FROM [$failureSchema].[DimCustomer];
GO
$domainDemo
GO
IF (SELECT COUNT(*) FROM [$failureSchema].[DimCustomer]) <> (SELECT rows_before FROM #domain_collision)
    OR OBJECT_ID(N'[$failureSchema].[$failureSchema.DimCustomer@email_is_valid]', N'P') IS NULL
    OR OBJECT_ID(N'[$failureSchema].[$failureSchema.DimCustomer@name_is_unique]', N'P') IS NULL
    THROW 51099, 'Rejected domain demo changed caller fixtures.', 1;
PRINT 'DOMAIN_COLLISION_PRESERVED';
"@ 'DOMAIN_COLLISION_PRESERVED' 51090 -ContinueOnError
    $uniqueRecipe = Read-RecipeSql $domainDocs 'Recipe 2: unique names'
    $domainRecipe = Read-RecipeSql $domainDocs 'Try invalid data safely'
    $emailTarget = "[$failureSchema].[$failureSchema.DimCustomer@email_is_valid]"
    $uniqueTarget = "[$failureSchema].[$failureSchema.DimCustomer@name_is_unique]"
    foreach ($mode in @('working', 'email_noop', 'unique_noop', 'email_error')) {
        Invoke-CheckSql $uniqueRecipe
        # SQL Server 2022 lacks REGEXP_LIKE; this is a failure-identity control, not regex validation.
        $emailBody = switch ($mode) {
            'email_noop' { 'AS RETURN;' }
            'email_error' { "AS THROW 51098, 'Unexpected email validator error', 1;" }
            default { @"
AS BEGIN
    IF EXISTS (SELECT 1 FROM [$failureSchema].[DimCustomer] WHERE Email = 'not-an-email')
        THROW 70001, 'Unit-test fail: DimCustomer emails must match the email pattern', 1;
END;
"@ }
        }
        Invoke-CheckSql ('EXEC(' + (Sql-Literal "ALTER PROCEDURE $emailTarget $emailBody") + ');')
        if ($mode -eq 'unique_noop') {
            Invoke-CheckSql ('EXEC(' + (Sql-Literal "ALTER PROCEDURE $uniqueTarget AS RETURN;") + ');')
        }
        $expectedError = if ($mode -eq 'working') { 0 } else { 70001 }
        $errorPattern = switch ($mode) {
            'email_noop' { '%The email rule must reject%none was caught%' }
            'unique_noop' { '%The uniqueness rule must reject%none was caught%' }
            'email_error' { '%Expected error number: 70001%Got error number: 51098%' }
            default { '%' }
        }
        $expectedOutput = if ($mode -eq 'working') {
            '(?s)Succeded: 0, failed: 2, errors: 0.*Succeded: 2, failed: 0, errors: 0'
        } else { "DOMAIN_CONTROL_PASS: $mode" }
        Invoke-CheckSql @"
DECLARE @caught int = 0, @message nvarchar(max);
BEGIN TRY
$domainRecipe
END TRY
BEGIN CATCH
    SELECT @caught = ERROR_NUMBER(), @message = ERROR_MESSAGE();
END CATCH;
IF @caught <> $expectedError OR ($expectedError <> 0 AND
    (@message IS NULL OR @message NOT LIKE $(Sql-Literal $errorPattern)))
BEGIN
    DECLARE @failure nvarchar(2048) = CONCAT(N'Invalid-data recipe control $mode; expected error $expectedError, got ', @caught, N': ', @message);
    THROW 51099, @failure, 1;
END;
IF (SELECT COUNT(*) FROM [$failureSchema].[DimCustomer]) <> 3
    OR EXISTS (SELECT 1 FROM [$failureSchema].[DimCustomer] WHERE CustomerID IN (4,5))
    THROW 51099, 'Invalid-data recipe did not remove only the bad demo rows.', 1;
PRINT 'DOMAIN_CONTROL_PASS: $mode';
"@ $expectedOutput
    }
    Write-Output 'PASS: negative-domain Markdown controls reject either no-op rule and unexpected errors; email regex not executed.'
    Write-Output 'Runner checks passed: selectors, registration/package compatibility and 20 ordered lifecycle scenarios with failure cleanup.'
}
finally {
    if ($owned) {
        Invoke-CheckSql $cleanup
    }
}
