[CmdletBinding()]
param(
    [ValidatePattern('^[A-Za-z0-9_.\\,-]+$')]
    [string]$SqlServer = $env:COMPUTERNAME
)

$ErrorActionPreference = 'Stop'

$project = Join-Path $PSScriptRoot 'ETL_Ventes'
$repo = Split-Path -Parent $PSScriptRoot
$source = Join-Path $project 'Charger_DM_Ventes.dtsx'
$directory = Join-Path $project 'bin/Agent'
$destination = Join-Path $directory 'Charger_DM_Ventes.dtsx'

$package = Get-Content -LiteralPath $source -Raw -Encoding utf8
foreach ($file in 'Client.xlsx', 'Produit.xlsx', 'Ventes.xlsx') {
    $path = (Resolve-Path -LiteralPath (Join-Path $repo "data/$file")).Path
    $escapedPath = [Security.SecurityElement]::Escape($path)
    $pattern = 'Data Source=[^;\r\n]+\\' + [Regex]::Escape($file) + ';'
    $package = [Regex]::Replace($package, $pattern, { param($match) "Data Source=$escapedPath;" })
}

foreach ($table in 'Dim_Client', 'Dim_Produit', 'Fact_Ventes') {
    $target = "[dbo].[$table]"
    $cleanup = "DELETE FROM dbo.$table;"
    if (-not $package.Contains($target) -or -not $package.Contains($cleanup)) {
        throw "Expected SSIS destination and cleanup statement for $table."
    }
    $package = $package.Replace($target, "[ssis_stage].[$table]")
    $package = $package.Replace($cleanup, "DELETE FROM ssis_stage.$table;")
}

[xml]$validatedPackage = $package
$dtsNamespace = 'www.microsoft.com/SqlServer/Dts'
$taskNamespace = 'www.microsoft.com/sqlserver/dts/tasks/sqltask'
$namespaces = [Xml.XmlNamespaceManager]::new($validatedPackage.NameTable)
$namespaces.AddNamespace('DTS', $dtsNamespace)
$namespaces.AddNamespace('SQLTask', $taskNamespace)

$cleanupTask = $validatedPackage.SelectSingleNode('//SQLTask:SqlTaskData', $namespaces)
$connectionId = $cleanupTask.GetAttribute('Connection', $taskNamespace)
$connection = $validatedPackage.SelectSingleNode(
    "/DTS:Executable/DTS:ConnectionManagers/DTS:ConnectionManager[@DTS:DTSID='$connectionId']/DTS:ObjectData/DTS:ConnectionManager",
    $namespaces
)
$connectionString = $connection.GetAttribute('ConnectionString', $dtsNamespace)
if ($connectionString -notmatch '(^|;)Initial Catalog=DM_Ventes(;|$)') {
    throw 'The SSIS destination must point to the DM_Ventes database.'
}
$connectionString = $connectionString -replace '(^|;)Data Source=[^;]*', ('${1}Data Source=' + $SqlServer)
$connection.SetAttribute('ConnectionString', $dtsNamespace, $connectionString)

New-Item -ItemType Directory -Path $directory -Force | Out-Null
[IO.File]::WriteAllText($destination, $validatedPackage.OuterXml)
Get-Item -LiteralPath $destination
