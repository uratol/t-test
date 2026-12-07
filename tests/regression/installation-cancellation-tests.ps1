# Native attention recovery. Use only the release harness's fresh owned database.
param([Parameter(Mandatory)] [string] $Server, [Parameter(Mandatory)] [string] $Database)
$ErrorActionPreference = 'Stop'
$installer = Get-Content -Raw (Join-Path $PSScriptRoot '..\..\install.sql')
$uninstaller = Get-Content -Raw (Join-Path $PSScriptRoot '..\..\uninstall.sql')
$pausePoint = @'
fixture(parameter_name, value);
'@
$pausedInstaller = $installer.Replace($pausePoint, $pausePoint + "`nWAITFOR DELAY ''00:00:15'';")
if ($pausedInstaller.Length -eq $installer.Length) { throw 'Installer attention pause point was not found.' }
$builder = [System.Data.SqlClient.SqlConnectionStringBuilder]::new()
$builder['Data Source'] = $Server
$builder['Initial Catalog'] = $Database
$builder['Integrated Security'] = $true
$builder['Encrypt'] = $true
$builder['TrustServerCertificate'] = $true
$control = [System.Data.SqlClient.SqlConnection]::new($builder.ConnectionString)
$worker = [System.Data.SqlClient.SqlConnection]::new($builder.ConnectionString)
$lookalike = '[tests].[replicate@install_00000000000000000000000000000000]'
$lookalikeOwned = $false
$originalDimensionStore = $true
$command = $null
$task = $null

function Invoke-Control([string] $Sql, [switch] $Scalar) {
    $cmd = $control.CreateCommand()
    $cmd.CommandText = $Sql
    $cmd.CommandTimeout = 180
    try {
        if ($Scalar) { return $cmd.ExecuteScalar() }
        $null = $cmd.ExecuteNonQuery()
    }
    finally { $cmd.Dispose() }
}
$ownedCount = @'
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;
SELECT COUNT(*) FROM sys.procedures p JOIN sys.sql_modules m ON p.object_id = m.object_id
WHERE p.schema_id = SCHEMA_ID(N'tests') AND DATALENGTH(p.name) = 100
AND p.name COLLATE Latin1_General_100_BIN2 LIKE N'replicate@install[_]' + REPLICATE(N'[0-9A-Fa-f]',32)
AND CHARINDEX(N'T-TEST installer-owned verification wrapper v1',m.definition COLLATE Latin1_General_100_BIN2) > 0;
'@
try {
    $control.Open()
    $worker.Open()
    $scopeCommand = $worker.CreateCommand()
    $scopeCommand.CommandText = "EXEC test.set_registration_scope N'session';"
    try { $null = $scopeCommand.ExecuteNonQuery() } finally { $scopeCommand.Dispose() }
    $originalDimensionStore = [bool](Invoke-Control "SELECT IIF(OBJECT_ID(N'test.test_dimension_values',N'U') IS NULL,0,1);" -Scalar)
    Invoke-Control "IF OBJECT_ID(N'$lookalike') IS NOT NULL THROW 51090,'Cancellation fixture collision.',1; EXEC(N'CREATE PROC $lookalike AS RETURN;');"
    $lookalikeOwned = $true
    foreach ($recovery in @('install', 'uninstall')) {
        $command = $worker.CreateCommand()
        $command.CommandText = $pausedInstaller
        $command.CommandTimeout = 5
        $task = $command.ExecuteNonQueryAsync()
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        while ((Invoke-Control $ownedCount -Scalar) -eq 0 -and -not $task.IsCompleted -and [DateTime]::UtcNow -lt $deadline) {
            Start-Sleep -Milliseconds 10
        }
        if ((Invoke-Control $ownedCount -Scalar) -ne 1 -or $task.IsCompleted) {
            throw 'The owned verification wrapper cancellation window was not observed.'
        }
        $staleName = Invoke-Control @'
SELECT TOP (1) QUOTENAME(OBJECT_SCHEMA_NAME(p.object_id))+N'.'+QUOTENAME(p.name)
FROM sys.procedures p JOIN sys.sql_modules m ON p.object_id=m.object_id
WHERE p.name LIKE N'replicate@install[_]%'
AND CHARINDEX(N'T-TEST installer-owned verification wrapper v1',m.definition COLLATE Latin1_General_100_BIN2)>0;
'@ -Scalar
        $staleLiteral = $staleName.Replace("'", "''")
        $timedOut = $false
        try { $null = $task.GetAwaiter().GetResult() }
        catch {
            $exception = $_.Exception
            while ($exception) {
                if ($exception -is [System.Data.SqlClient.SqlException] -and
                    @($exception.Errors | Where-Object Number -eq -2).Count -gt 0) {
                    $timedOut = $true
                }
                $exception = $exception.InnerException
            }
            if (-not $timedOut) { throw }
        }
        if (-not $timedOut) { throw 'Expected native timeout attention was not observed.' }
        if ((Invoke-Control $ownedCount -Scalar) -ne 1) {
            throw 'Attention did not leave the expected interrupted wrapper fixture.'
        }
        $rollback = $worker.CreateCommand()
        $rollback.CommandText = 'IF @@TRANCOUNT > 0 ROLLBACK;'
        try { $null = $rollback.ExecuteNonQuery() } finally { $rollback.Dispose() }
        $scopeCommand = $worker.CreateCommand()
        $scopeCommand.CommandText = "SELECT CONVERT(nvarchar(7), SESSION_CONTEXT(N'ttest:vectors:scope'));"
        try {
            if ($scopeCommand.ExecuteScalar() -ne 'session') { throw 'Installer attention changed caller registration scope.' }
        }
        finally { $scopeCommand.Dispose() }
        $command.Dispose()
        $command = $null
        Invoke-Control "EXEC test.vector N'$staleLiteral',N'1,N''x''';"
        Invoke-Control $(if ($recovery -eq 'install') { $installer } else { $uninstaller })
        if ((Invoke-Control $ownedCount -Scalar) -ne 0) { throw "$recovery left an interrupted verification wrapper." }
        Invoke-Control @"
IF EXISTS (SELECT 1 FROM test.test_vectors WHERE procedure_name=N'$staleLiteral')
    OR EXISTS (SELECT 1 FROM test.test_dimension_values WHERE procedure_name=N'$staleLiteral')
    THROW 51099,'Recovery left interrupted wrapper registrations.',1;
"@
        Invoke-Control "IF OBJECT_ID(N'$lookalike',N'P') IS NULL THROW 51099,'Recovery dropped an unmarked user lookalike.',1;"
    }
    Write-Output 'PASS: actual installer attention; reinstall/uninstall reclaim owned wrappers and preserve user lookalikes.'
}
finally {
    if ($command) {
        $command.Cancel()
        if ($task) { try { $null = $task.GetAwaiter().GetResult() } catch {} }
        $command.Dispose()
    }
    $worker.Dispose()
    if ($control.State -eq 'Open') {
        if ($lookalikeOwned) { Invoke-Control "DROP PROC IF EXISTS $lookalike;" }
        Invoke-Control $installer
        if (-not $originalDimensionStore) {
            Invoke-Control "IF OBJECT_ID(N'test.test_dimension_values',N'U') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM test.test_dimension_values) DROP TABLE test.test_dimension_values;"
        }
    }
    $control.Dispose()
}
