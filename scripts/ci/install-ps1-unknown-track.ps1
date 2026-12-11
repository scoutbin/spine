# Fails unless install.ps1 rejects an unknown EXAMPLE_TRACK before any download.
param([Parameter(Mandatory)][string]$Path)

$ErrorActionPreference = 'Continue'
$env:EXAMPLE_TRACK = 'Beta'
$out = & powershell -NoProfile -ExecutionPolicy Bypass -File $Path 2>&1 | Out-String
Write-Host $out
if ($LASTEXITCODE -eq 0) { throw 'install.ps1 accepted an unknown track' }
if ($out -notmatch 'EXAMPLE_TRACK must be one of stable, alpha, beta or rc') { throw 'unexpected error message' }
# The runner appends `exit $LASTEXITCODE`, which would fail the step on the expected non-zero exit above.
exit 0
