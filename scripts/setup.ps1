$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

function Confirm-SetupAction([string]$Prompt) {
    $answer = Read-Host "$Prompt [Y/n]"
    return [string]::IsNullOrWhiteSpace($answer) -or $answer -match '^(?i:y|yes)$'
}

function Get-EnvValue([string]$Name) {
    $line = Get-Content ".env" |
        Where-Object { $_ -match "^\s*$([regex]::Escape($Name))=" } |
        Select-Object -Last 1
    if (-not $line) { return "" }
    return (($line -replace "^\s*$([regex]::Escape($Name))=", "").Trim().Trim('"').Trim("'"))
}

function Protect-ComposeEnvFile {
    if ([System.Environment]::OSVersion.Platform -ne [System.PlatformID]::Win32NT) {
        & chmod 600 ".env"
        if ($LASTEXITCODE -ne 0) { throw "Could not restrict permissions on .env." }
        return
    }

    $acl = Get-Acl -LiteralPath ".env"
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($rule in @($acl.Access)) {
        [void]$acl.RemoveAccessRuleSpecific($rule)
    }

    $sids = @(
        [System.Security.Principal.WindowsIdentity]::GetCurrent().User
        [System.Security.Principal.SecurityIdentifier]::new("S-1-5-18")
        [System.Security.Principal.SecurityIdentifier]::new("S-1-5-32-544")
    )
    foreach ($sid in $sids) {
        $rule = [System.Security.AccessControl.FileSystemAccessRule]::new(
            $sid,
            [System.Security.AccessControl.FileSystemRights]::FullControl,
            [System.Security.AccessControl.AccessControlType]::Allow
        )
        $acl.SetAccessRule($rule)
    }
    Set-Acl -LiteralPath ".env" -AclObject $acl
}

function Set-DbPassword([string]$Password) {
    $lines = [System.Collections.Generic.List[string]]::new()
    $found = $false
    foreach ($line in Get-Content ".env") {
        if ($line -match '^DB_PASSWORD=') {
            if (-not $found) { $lines.Add("DB_PASSWORD=$Password") }
            $found = $true
        } else {
            $lines.Add($line)
        }
    }
    if (-not $found) { $lines.Add("DB_PASSWORD=$Password") }
    [System.IO.File]::WriteAllLines(
        (Join-Path (Get-Location) ".env"),
        $lines.ToArray(),
        [System.Text.UTF8Encoding]::new($false)
    )
}

function Read-LocalDbPassword {
    while ($true) {
        $securePassword = Read-Host "Choose a DB_PASSWORD (12+ letters, numbers, dot, underscore, or hyphen)" -AsSecureString
        $passwordPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
        try {
            $password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($passwordPointer)
        } finally {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($passwordPointer)
        }
        if (($password -cnotmatch '^[A-Za-z0-9._-]{12,}$') -or
            ($password -ceq "change-this-local-password")) {
            Write-Host "Use at least 12 allowed characters and do not use the example placeholder."
            continue
        }

        $secureConfirmation = Read-Host "Confirm DB_PASSWORD" -AsSecureString
        $confirmationPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureConfirmation)
        try {
            $confirmation = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($confirmationPointer)
        } finally {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($confirmationPointer)
        }
        if ($password -ceq $confirmation) { return $password }
        Write-Host "Passwords did not match; try again."
    }
}

if (-not (Test-Path ".env")) {
    if (-not (Test-Path ".env.example")) {
        throw "Missing .env.example; cannot create the root Compose environment file."
    }
    if (-not (Confirm-SetupAction "Copy .env.example to .env?")) {
        throw "Create .env from .env.example, then rerun setup."
    }
    Copy-Item ".env.example" ".env"
    Write-Host "Created root .env."
}

$dbPassword = Get-EnvValue "DB_PASSWORD"
if ([string]::IsNullOrWhiteSpace($dbPassword) -or $dbPassword -ceq "change-this-local-password") {
    $dbPassword = Read-LocalDbPassword
    Set-DbPassword $dbPassword
}
$dbPassword = $null
Remove-Item Env:DB_PASSWORD -ErrorAction SilentlyContinue
Protect-ComposeEnvFile

$scaffoldLaravel = $false
if (-not (Test-Path "src/artisan" -PathType Leaf)) {
    if (-not (Confirm-SetupAction "Laravel source is missing. Scaffold the React starter kit in src/?")) {
        throw "Add the Laravel application under src/, then rerun setup."
    }
    $scaffoldLaravel = $true
} elseif (-not (Test-Path "src/composer.lock" -PathType Leaf) -or
    -not (Test-Path "src/package-lock.json" -PathType Leaf)) {
    throw "Laravel source is incomplete: src/composer.lock and src/package-lock.json are required."
}

function Get-DotEnvValue([string]$Name, [string]$Default) {
    $environmentValue = [Environment]::GetEnvironmentVariable($Name)
    if (-not [string]::IsNullOrWhiteSpace($environmentValue)) { return $environmentValue }

    $line = Get-Content ".env" |
        Where-Object { $_ -match "^\s*$([regex]::Escape($Name))=" } |
        Select-Object -Last 1
    if (-not $line) { return $Default }
    return (($line -replace "^\s*$([regex]::Escape($Name))=", "").Trim().Trim('"').Trim("'"))
}

Write-Host "Docker context: $(docker context show)"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$composeProject = Get-DotEnvValue "COMPOSE_PROJECT_NAME" "projectone"
Write-Host "Compose project: $composeProject"

docker compose config -q
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

docker compose build setup
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

docker compose up -d postgres redis
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

if ($scaffoldLaravel) {
    New-Item -ItemType Directory -Force "src" | Out-Null
    docker compose --profile bootstrap run --rm --no-deps --entrypoint bash setup /opt/docker/scaffold.sh
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

$env:LOCAL_UID = if ($env:LOCAL_UID) { $env:LOCAL_UID } else { "1000" }
$env:LOCAL_GID = if ($env:LOCAL_GID) { $env:LOCAL_GID } else { "1000" }
docker compose --profile bootstrap run --rm setup
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

docker compose up -d --build
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$appPort = Get-DotEnvValue "APP_PORT" "8080"
$vitePort = Get-DotEnvValue "VITE_PORT" "5173"
$reverbPort = Get-DotEnvValue "REVERB_PORT" "6001"

Write-Host ""
Write-Host "Application: http://localhost:$appPort"
Write-Host "Vite:        http://localhost:$vitePort"
Write-Host "Reverb:      ws://localhost:$reverbPort"
