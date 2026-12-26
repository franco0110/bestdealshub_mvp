$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT) {
    throw "Production backups must run from an authorized Linux or WSL2 environment. Run: bash scripts/backup-production.sh"
}

$bash = Get-Command "bash" -ErrorAction SilentlyContinue
if (-not $bash) {
    throw "Bash is required for the binary-safe production backup workflow."
}

& $bash.Source "scripts/backup-production.sh"
exit $LASTEXITCODE
