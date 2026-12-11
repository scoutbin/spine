# Packs and pushes the Chocolatey package. choco only runs on Windows.
# Usage: chocolatey.ps1 pack|push
# Environment: TAG, ID, and CHOCOLATEY_API_KEY for push.
param(
  [Parameter(Mandatory)][ValidateSet('pack', 'push')][string]$Action
)
$ErrorActionPreference = 'Stop'

function Invoke-Pack {
  go tool spine package chocolatey --tag $env:TAG
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  New-Item -ItemType Directory -Path dist/nupkg | Out-Null
  choco pack "dist/packages/chocolatey/$env:ID.nuspec" --output-directory dist/nupkg --no-progress
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

# The community repository answers 409 Conflict for an approved version, so
# a re-run skips the push. A version still in moderation accepts the push again.
function Invoke-Push {
  $nupkg = @(Get-ChildItem -Path dist/nupkg -Filter '*.nupkg')
  if ($nupkg.Count -ne 1) { throw "Expected one .nupkg in dist/nupkg, found $($nupkg.Count)" }
  $nupkg = $nupkg[0].FullName
  $output = choco push $nupkg --source https://push.chocolatey.org/ --api-key $env:CHOCOLATEY_API_KEY --no-progress 2>&1 | Out-String
  $code = $LASTEXITCODE
  Write-Output $output
  if ($code -eq 0) { exit 0 }
  if ($output -match '\b409\b') {
    Write-Output "$env:ID $env:TAG is already on Chocolatey. Nothing to push."
    exit 0
  }
  Write-Output "::error::Could not push $env:ID $env:TAG to Chocolatey."
  exit 1
}

switch ($Action) {
  'pack' { Invoke-Pack }
  'push' { Invoke-Push }
}
