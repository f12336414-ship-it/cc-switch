[CmdletBinding()]
param(
  [string]$Remote = "upstream",
  [string]$Ref = "main"
)

$ErrorActionPreference = "Stop"

function Invoke-Checked {
  param(
    [Parameter(Mandatory = $true)]
    [string]$Label,
    [Parameter(Mandatory = $true)]
    [scriptblock]$Command
  )

  Write-Host "`n==> $Label" -ForegroundColor Cyan
  & $Command
  if ($LASTEXITCODE -ne 0) {
    throw "$Label failed (exit code $LASTEXITCODE). The installed enhanced build was not replaced."
  }
}

function Assert-EnhancedBuildProtection {
  $distributionMarker = Get-Content -LiteralPath "src/config/distribution.ts" -Raw
  if ($distributionMarker -notmatch 'IS_CODEX_DISPLAY_BUILD\s*=\s*true') {
    throw "Frontend enhanced-build protection is missing or disabled."
  }

  $cargoManifest = Get-Content -LiteralPath "src-tauri/Cargo.toml" -Raw
  if ($cargoManifest -notmatch 'default\s*=\s*\[\s*"codex-display-build"\s*\]') {
    throw "Backend enhanced-build protection is not the default Cargo feature."
  }

  $bundleConfig = Get-Content -LiteralPath "src-tauri/tauri.codex-display.conf.json" -Raw |
    ConvertFrom-Json
  if ($bundleConfig.bundle.createUpdaterArtifacts -ne $false) {
    throw "Protected bundle configuration must disable updater artifacts."
  }
}

$repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path
Push-Location -LiteralPath $repoRoot

try {
  $dirty = (& git status --porcelain) -join "`n"
  if ($LASTEXITCODE -ne 0) {
    throw "Unable to inspect the Git worktree."
  }
  if (-not [string]::IsNullOrWhiteSpace($dirty)) {
    throw "The worktree is not clean. Commit the enhanced feature stack before upgrading."
  }

  $branch = (& git branch --show-current).Trim()
  if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($branch)) {
    throw "Upgrade requires a named enhanced-build branch."
  }
  if ($branch -in @("main", "master")) {
    throw "Refusing to rebase the upstream branch. Switch to the long-lived codex-display branch first."
  }

  Assert-EnhancedBuildProtection

  $timestamp = Get-Date -Format "yyyyMMdd-HHmmssfff"
  $backupBranch = "backup/codex-display-$timestamp"
  Invoke-Checked "Create rollback branch $backupBranch" {
    git branch $backupBranch HEAD
  }

  $isShallow = ((& git rev-parse --is-shallow-repository).Trim() -eq "true")
  if ($isShallow) {
    Invoke-Checked "Fetch full upstream history and tags" {
      git fetch --unshallow $Remote --tags
    }
  } else {
    Invoke-Checked "Fetch upstream history and tags" {
      git fetch $Remote --tags --prune
    }
  }

  $target = "$Remote/$Ref"
  & git rev-parse --verify "$target^{commit}" *> $null
  if ($LASTEXITCODE -ne 0) {
    $target = $Ref
    & git rev-parse --verify "$target^{commit}" *> $null
    if ($LASTEXITCODE -ne 0) {
      throw "Upstream target '$Remote/$Ref' or '$Ref' does not exist."
    }
  }

  Write-Host "`n==> Rebase enhanced feature stack onto $target" -ForegroundColor Cyan
  & git rebase $target
  if ($LASTEXITCODE -ne 0) {
    & git rebase --abort
    throw "The enhancement no longer applies cleanly. Rebase was aborted; resolve it manually from $backupBranch."
  }

  # The rebase may have changed build configuration. Re-check before running any
  # expensive gates or producing an installer.
  Assert-EnhancedBuildProtection

  Invoke-Checked "Install locked frontend dependencies" {
    pnpm install --frozen-lockfile
  }
  Invoke-Checked "Type-check frontend" {
    pnpm typecheck
  }
  Invoke-Checked "Run frontend regression suite" {
    pnpm test:unit
  }
  Invoke-Checked "Check Rust formatting" {
    cargo fmt --manifest-path src-tauri/Cargo.toml --all --check
  }
  Invoke-Checked "Run Rust lint gates" {
    cargo clippy --manifest-path src-tauri/Cargo.toml --all-targets -- -D warnings
  }
  Invoke-Checked "Run Rust regression suite" {
    cargo test --manifest-path src-tauri/Cargo.toml
  }
  Invoke-Checked "Build protected enhanced installer" {
    pnpm build:codex-display
  }

  $bundlePath = Join-Path $repoRoot "src-tauri/target/release/bundle"
  Write-Host "`nEnhanced upgrade candidate passed every gate." -ForegroundColor Green
  Write-Host "The current installed app was not changed automatically."
  Write-Host "Review and install the artifact under: $bundlePath"
  Write-Host "Rollback source branch: $backupBranch"
}
finally {
  Pop-Location
}
