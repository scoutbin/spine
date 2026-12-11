# Renders the Chocolatey package against the local archives, then installs, runs and uninstalls it from a local source.
# Run from the workspace root after the dist artifact is downloaded.
# Needs MANIFEST and CI_TAG.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$base = ([uri](Resolve-Path dist).Path).AbsoluteUri
go run ./cmd/spine --manifest $env:MANIFEST package chocolatey --tag $env:CI_TAG --dist dist --out packages --base-url $base
New-Item -ItemType Directory -Path nupkg | Out-Null
choco pack packages/chocolatey/scoutbin-example.nuspec --output-directory nupkg --no-progress
choco install scoutbin-example --source (Resolve-Path nupkg).Path --yes --no-progress

$line = example --version
Write-Output $line
if ($line -notlike "example $env:CI_TAG (commit *") { throw 'example printed an unexpected version line' }
if ((xmpl --version) -ne $line) { throw 'xmpl --version differs from example --version' }

choco uninstall scoutbin-example --yes --no-progress
foreach ($name in 'example', 'xmpl') {
  if (Get-Command $name -ErrorAction SilentlyContinue) { throw "$name is still on PATH after the uninstall" }
}
