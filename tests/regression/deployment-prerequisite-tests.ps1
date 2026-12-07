# Native regression: run only in the release harness's fresh owned database.
param([Parameter(Mandatory)] [string] $Server, [Parameter(Mandatory)] [string] $Database)
$ErrorActionPreference = 'Stop'
$repo = Join-Path $PSScriptRoot '..\..'
$installer = Get-Content -Raw (Join-Path $repo 'install.sql')
$uninstaller = Get-Content -Raw (Join-Path $repo 'uninstall.sql')
$builder = [System.Data.SqlClient.SqlConnectionStringBuilder]::new()
$builder['Data Source'] = $Server
$builder['Initial Catalog'] = $Database
$builder['Integrated Security'] = $true
$builder['TrustServerCertificate'] = $true
$connection = [System.Data.SqlClient.SqlConnection]::new($builder.ConnectionString)
$selectStarOwned = $false
function Execute([string] $sql, [switch] $Scalar) {
    $command = $connection.CreateCommand()
    $command.CommandText = $sql
    $command.CommandTimeout = 180
    try {
        if ($Scalar) { return $command.ExecuteScalar() }
        $null = $command.ExecuteNonQuery()
    } finally { $command.Dispose() }
}
$fingerprint = @'
SELECT CONVERT(varchar(64), HASHBYTES('SHA2_256',
    STRING_AGG(CONVERT(nvarchar(max),CONCAT(o.object_id,N':',m.definition)),N'')
    WITHIN GROUP(ORDER BY o.object_id)),2)
FROM sys.objects o JOIN sys.sql_modules m ON o.object_id=m.object_id
WHERE o.schema_id IN(SCHEMA_ID(N'test'),SCHEMA_ID(N'tests'));
'@
function Reject-Unchanged([string] $sql, [string] $pattern) {
    $before = Execute $fingerprint -Scalar
    $rejected = $false
    try { Execute $sql }
    catch { if ($_ -notmatch $pattern) { throw }; $rejected = $true }
    if (-not $rejected -or (Execute $fingerprint -Scalar) -ne $before) {
        throw 'Unsupported deployment did not reject before changing definitions.'
    }
}
try {
    $connection.Open()
    Execute "IF OBJECT_ID(N'[tests].[math.stdev@value_2]') IS NOT NULL OR OBJECT_ID(N'[tests].[stdev@custom_smoke]') IS NOT NULL OR SCHEMA_ID(N'select_star') IS NOT NULL THROW 51090,'Deployment fixture collision.',1;"
    Execute "ALTER DATABASE [$Database] SET COMPATIBILITY_LEVEL=120;"
    Reject-Unchanged $installer 'Required native JSON features'
    Execute "ALTER DATABASE [$Database] SET COMPATIBILITY_LEVEL=150;"
    Execute $installer
    Reject-Unchanged (Get-Content -Raw (Join-Path $repo 'tests\samples\stdev\install-stdev-tests.sql')) 'GENERATE_SERIES'
    Execute 'CREATE PROC [tests].[stdev@custom_smoke] AS RETURN;'
    try { Execute $installer }
    finally { Execute 'DROP PROC [tests].[stdev@custom_smoke];' }
    Execute 'CREATE PROC [tests].[math.stdev@value_2] AS RETURN;'
    try { Reject-Unchanged $installer 'GENERATE_SERIES' }
    finally { Execute 'DROP PROC [tests].[math.stdev@value_2];' }
    Execute "ALTER DATABASE [$Database] SET COMPATIBILITY_LEVEL=160;"
    $escaped = $uninstaller.Replace("'", "''")
    $guard = @"
DECLARE @definition nvarchar(max)=OBJECT_DEFINITION(OBJECT_ID(N'test.run'));
SET IMPLICIT_TRANSACTIONS ON;
EXEC(N'$escaped');
IF (@@OPTIONS & 2)=0 OR @@TRANCOUNT<>0
    THROW 51099,'Uninstall changed caller implicit state.',1;
SET IMPLICIT_TRANSACTIONS OFF;
IF OBJECT_DEFINITION(OBJECT_ID(N'test.run')) IS DISTINCT FROM @definition
    THROW 51099,'Implicit rejection changed framework.',1;
"@
    Reject-Unchanged $guard 'IMPLICIT_TRANSACTIONS OFF'
    Execute 'SET IMPLICIT_TRANSACTIONS OFF; IF @@TRANCOUNT>0 ROLLBACK;'
    $blocks = [regex]::Split((Get-Content -Raw (Join-Path $repo 'tests\samples\select-star\install-select-star-tests.sql')), '(?m)^GO\s*$')
    Execute $blocks[0]
    $selectStarOwned = $true
    foreach ($block in $blocks[1..2]) { Execute $block }
    Execute "EXEC select_star.test_data N'Ordinary values',N'object_id,name',N'object_id,name';"
    $failed = $false
    try {
        Execute "EXEC select_star.test_data N'Same-type changed values',N'object_id,name',N'object_id,CAST(REPLACE(name,N''r'',N''x'') AS nvarchar(128)) AS name';"
    } catch {
        if ($_ -notmatch 'Unit-test fail:.*Same-type changed values' -or $_ -match 'schema') { throw }
        $failed = $true
    }
    if (-not $failed -or (Execute "SELECT COUNT(*) FROM sys.views WHERE schema_id=SCHEMA_ID(N'select_star') AND name LIKE N'[_]data[_]%';" -Scalar) -ne 0) {
        throw 'Persistent-view data check failed to reject changes or leaked views.'
    }
    Write-Output 'PASS: compatibility prerequisites reject before mutation; implicit uninstall state; persistent-view data positives, negatives and cleanup.'
} finally {
    if ($connection.State -eq 'Open') {
        Execute "SET IMPLICIT_TRANSACTIONS OFF; IF @@TRANCOUNT>0 ROLLBACK; ALTER DATABASE [$Database] SET COMPATIBILITY_LEVEL=160;"
        if ($selectStarOwned) { Execute 'DROP PROC IF EXISTS select_star.test,select_star.test_data; DROP SCHEMA select_star;' }
    }
    $connection.Dispose()
}
