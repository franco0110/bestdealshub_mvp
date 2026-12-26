$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

function Invoke-BestEffortDocker([string]$Label, [string[]]$Arguments) {
    try {
        & docker @Arguments
    } catch {
        Write-Warning "$Label failed: $($_.Exception.Message)"
        return
    }
    if ($LASTEXITCODE -ne 0) {
        Write-Warning "$Label exited with code $LASTEXITCODE."
    }
}

Write-Host "== Docker versions =="
docker version
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

docker compose version
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "== Compose validation =="
docker compose config -q
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "== Services =="
docker compose ps -a
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "== Recent logs =="
Invoke-BestEffortDocker "Recent service logs" @(
    "compose", "logs", "--tail=80", "setup", "app", "nginx", "vite",
    "postgres", "redis", "horizon", "reverb", "scheduler"
)

if (Test-Path "src/artisan") {
    Write-Host "== Laravel ==" 
    Invoke-BestEffortDocker "Laravel about" @("compose", "exec", "-T", "app", "php", "artisan", "about")
    Write-Host "== Migration status ==" 
    Invoke-BestEffortDocker "Migration status" @(
        "compose", "exec", "-T", "app", "php", "artisan", "migrate:status"
    )
}
