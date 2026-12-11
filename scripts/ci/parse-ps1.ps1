# Fails when the PowerShell script at Path has syntax errors.
param([Parameter(Mandatory)][string]$Path)

$errors = $null
[System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $Path).Path, [ref]$null, [ref]$errors) | Out-Null
foreach ($e in $errors) { Write-Host "::error::$($e.Message)" }
if ($errors.Count -gt 0) { exit 1 }
