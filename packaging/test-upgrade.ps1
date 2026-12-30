# Run after the clean install on the disposable Windows Actions runner.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP) { throw 'Requires Windows Actions.' }
$dest = Join-Path $env:RUNNER_TEMP 'Oyudent Installed'
$exe = Join-Path $dest 'oyudent_pos.exe'
$manifest = Join-Path $dest 'data/flutter_assets/pubspec.yaml'
$expected = Get-Content $manifest -Raw
if ($expected -notmatch '(?m)^version:\s*(\d+\.\d+\.\d+)') { throw 'Missing installed version.' }
$version = $Matches[1]
$installer = (Get-Item "build/installers/Oyudent-POS-$version-windows-x64.exe").FullName
$token = [guid]::NewGuid().ToString()
$sentinel = Join-Path $env:LOCALAPPDATA "Oyudent POS/drafts/upgrade-test-$token.json"
New-Item -ItemType Directory -Path (Split-Path $sentinel) -Force | Out-Null
try {
    Set-Content -LiteralPath $sentinel -Value $token -NoNewline
    # Simulate an older bundle in the temporary custom install directory.
    Set-Content -LiteralPath $manifest -Value 'version: 0.0.1+1'
    $caller = Start-Process $exe -WorkingDirectory $dest -PassThru
    Start-Sleep -Seconds 3
    if ($caller.HasExited) { throw 'POS exited before update.' }
    $flags = "/SILENT /NORESTART /NOCLOSEAPPLICATIONS /NORESTARTAPPLICATIONS /POSUPDATE=1 /POSPID=$($caller.Id)"
    # Start-Process -Wait would also wait for the restarted POS.
    $setup = Start-Process $installer -ArgumentList $flags -PassThru
    Start-Sleep -Seconds 2
    if ($caller.HasExited -or $setup.HasExited) { throw 'Setup did not wait for POS.' }
    if (!$caller.CloseMainWindow()) { $caller.Kill() } # Noninteractive CI desktop
    if (!$caller.WaitForExit(10000)) { throw 'Test POS failed to exit.' }
    if (!$setup.WaitForExit(120000)) { throw 'Update timed out.' }
    if ($setup.ExitCode -ne 0) { throw "Update exited with code $($setup.ExitCode)." }
    Start-Sleep -Seconds 5
    $apps = @(Get-Process oyudent_pos -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe })
    if ($apps.Count -ne 1) { throw 'Expected exactly one relaunched POS at the original path.' }
    if ((Get-Content $manifest -Raw) -cne $expected) { throw 'Installer did not restore the versioned bundle.' }
    if ((Get-Content $sentinel -Raw) -cne $token) { throw 'Local draft data changed.' }
    Write-Host "Verified POS $version in-place install, relaunch and local draft retention."
} finally {
    Get-Process oyudent_pos -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $exe } | Stop-Process -Force
    Remove-Item -LiteralPath $sentinel -ErrorAction SilentlyContinue
}
