# Demarrage de la recette PostgreSQL 17 : processus utilisateur, console cachee, sans capture de la sortie de pg_ctl (lecon E1b-3d).
$ErrorActionPreference = "Continue"
$root = if ($env:ZENORIA_PG17) { $env:ZENORIA_PG17 } else { Join-Path $HOME "pg17-recette" }; $bin = "$root\pgsql\bin"; $data = "$root\data"; $logs = "$root\logs"
$procs = @(Get-Process postgres -ErrorAction SilentlyContinue).Count
$port = @(Get-NetTCPConnection -LocalPort 55432 -ErrorAction SilentlyContinue).Count
$pidf = Test-Path "$data\postmaster.pid"
$hba = @(Get-Content "$data\pg_hba.conf" | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*#' })
$hbaOk = ($hba.Count -eq 1) -and ($hba[0] -match '^host\s+all\s+all\s+127\.0\.0\.1/32\s+scram-sha-256\s*$')
Write-Output "avant : processus=$procs ; port occupe=$port ; postmaster.pid=$pidf ; pg_hba conforme=$hbaOk"
if ($procs -or $port -or $pidf -or -not $hbaOk) { Write-Output "KO avant demarrage : aucun lancement"; exit 1 }
$p = Start-Process -FilePath "$bin\pg_ctl.exe" -ArgumentList @('start','-D',"`"$data`"",'-l',"`"$logs\pg_ctl-start.log`"",'-w','-t','55') -WindowStyle Hidden -PassThru
if (-not $p.WaitForExit(60000)) { Write-Output "KO : delai depasse"; exit 2 }
& "$bin\pg_ctl.exe" status -D $data *> $null; $st = $LASTEXITCODE
$ec = (Get-NetTCPConnection -State Listen -LocalPort 55432 -ErrorAction SilentlyContinue | ForEach-Object { $_.LocalAddress }) -join ','
Write-Output "pg_ctl start code=$($p.ExitCode) ; status=$st ; ecoute=$ec"
if ($ec -ne '127.0.0.1') { Write-Output "KO : ecoute inattendue" ; exit 3 }
exit $p.ExitCode
