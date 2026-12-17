# E1b option A : transforme le CSV exporte de l'editeur SQL Supabase en fichier SQL de structure, puis controle.
# Aucune connexion reseau. N'affiche jamais le contenu des fichiers (seulement comptes, numeros de ligne, empreintes).
param(
  [Parameter(Mandatory = $true)][string]$Csv,
  [string]$Dest,
  [switch]$Essai
)
$ErrorActionPreference = "Continue"
$root = if ($env:ZENORIA_PG17) { $env:ZENORIA_PG17 } else { Join-Path $HOME "pg17-recette" }
$ko = 0; $rapport = New-Object System.Collections.Generic.List[string]
function Etape($t) { Write-Host ""; Write-Host "=== $t" -ForegroundColor Cyan }
function Ok($t) { Write-Host "  OK  $t" -ForegroundColor Green; $rapport.Add("OK  $t") }
function Ko($t) { Write-Host "  KO  $t" -ForegroundColor Red; $rapport.Add("KO  $t"); $script:ko++ }
function Info($t) { Write-Host "  $t"; $rapport.Add("    $t") }

$attendues = @{ 0='contexte'; 1='extensions'; 2='types_enum'; 3='types_domaine'; 4='types_composites'; 5='sequences'; 6='tables'; 7='fonctions';
  8='valeurs_par_defaut'; 9='vues'; 10='fonctions_atomiques'; 11='sequences_rattachement'; 12='contraintes_cles'; 13='contraintes_check';
  14='contraintes_etrangeres'; 15='index'; 16='declencheurs'; 17='rls'; 18='politiques_rls'; 19='proprietaires'; 20='droits'; 21='droits_par_defaut';
  22='commentaires'; 30='info_declencheurs_hors_public'; 31='info_auth_users_colonnes'; 32='info_fonctions_auth'; 33='info_publications';
  34='info_roles'; 35='info_non_traites' }

Etape "1. Lecture du CSV"
if (-not (Test-Path -LiteralPath $Csv)) { Write-Host "KO : fichier CSV introuvable : $Csv" -ForegroundColor Red; exit 1 }
$brut = [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $Csv).Path, [System.Text.Encoding]::UTF8).TrimStart([char]0xFEFF)
$lignes = $brut -split "`r?`n"
$debut = -1; for ($i = 0; $i -lt $lignes.Count; $i++) { if ($lignes[$i] -match '^"?ordre"?,"?categorie"?,"?nb"?,"?ddl"?\s*$') { $debut = $i; break } }
if ($debut -lt 0) { Write-Host "KO : en-tete ordre,categorie,nb,ddl absent : ce n'est pas l'export attendu" -ForegroundColor Red; exit 1 }
$rows = @(($lignes[$debut..($lignes.Count - 1)] -join "`n") | ConvertFrom-Csv)
Info "lignes de resultat : $($rows.Count) (attendu : $($attendues.Count))"
$parOrdre = @{}; foreach ($r in $rows) { $parOrdre[[int]$r.ordre] = $r }
$ok = ($rows.Count -eq $attendues.Count)
foreach ($k in ($attendues.Keys | Sort-Object)) { if (-not $parOrdre.ContainsKey($k) -or $parOrdre[$k].categorie -ne $attendues[$k]) { $ok = $false; Info "categorie manquante ou inattendue : $k $($attendues[$k])" } }
if ($ok) { Ok "export complet : $($rows.Count) categories attendues" } else { Ko "export incomplet ou modifie (ne pas poursuivre)"; }

$horodatage = Get-Date -Format "yyyyMMdd-HHmmss"
if (-not $Dest) { $Dest = if ($Essai) { "$root\schema-essai\$horodatage" } else { "$root\schema-prod\$horodatage" } }
if (Test-Path $Dest) { Write-Host "KO : dossier de sortie deja present : $Dest" -ForegroundColor Red; exit 1 }
New-Item -ItemType Directory -Path $Dest -Force | Out-Null

Etape "2. Contexte de l'extraction"
$ctx = "$($parOrdre[0].ddl)"
$version = if ($ctx -match 'version=([^ ;]+)') { $Matches[1] } else { '?' }
$sp = if ($ctx -match 'search_path=\[([^\]]*)\]') { $Matches[1] } else { $null }
$ro = if ($ctx -match 'lecture_seule=(\w+)') { $Matches[1] } else { '?' }
Info "version serveur : $version ; search_path : [$sp] ; transaction en lecture seule : $ro"
if (-not $Essai) { if ($version -match '^17\.11') { Ok "serveur en 17.11" } else { Ko "version serveur inattendue : $version" } }
if ($null -eq $sp) { Ko "search_path illisible" }
elseif ($sp -eq '') { Ok "noms entierement qualifies (search_path vide)" }
else { Info "ATTENTION : noms non qualifies ; le fichier sera rejoue avec search_path = $sp" }

Etape "3. Fichier SQL de structure"
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("-- Zenoria : structure du schema public reconstituee depuis le catalogue (E1b option A). Extrait du $horodatage. Ne pas publier.")
[void]$sb.AppendLine("-- $ctx")
[void]$sb.AppendLine("SET check_function_bodies = false;")
[void]$sb.AppendLine("SET client_min_messages = warning;")
[void]$sb.AppendLine("SELECT pg_catalog.set_config('search_path', '$(if ($sp) { $sp -replace "'", "''" })', false);")
$total = 0
foreach ($k in 2..22) {
  $r = $parOrdre[$k]; if (-not $r) { continue }
  [void]$sb.AppendLine(""); [void]$sb.AppendLine("-- === $($k.ToString('00')) $($r.categorie) ($($r.nb))")
  if ($r.ddl) { [void]$sb.AppendLine(($r.ddl -replace "`r`n", "`n")) }
  $total += [int]$r.nb
  Info ("{0,-24} : {1}" -f $r.categorie, $r.nb)
}
$fSql = "$Dest\schema-public-reconstruit.sql"
[System.IO.File]::WriteAllText($fSql, ($sb.ToString() -replace "`r`n", "`n"), (New-Object System.Text.UTF8Encoding($false)))
Ok "schema-public-reconstruit.sql ecrit ($total instructions ou objets)"

$si = New-Object System.Text.StringBuilder
foreach ($k in 0, 1, 30, 31, 32, 33, 34, 35) { $r = $parOrdre[$k]; if (-not $r) { continue }; [void]$si.AppendLine("## $($r.categorie) ($($r.nb))"); [void]$si.AppendLine(($r.ddl -replace "`r`n", "`n")); [void]$si.AppendLine("") }
$fInfo = "$Dest\informations.txt"
[System.IO.File]::WriteAllText($fInfo, ($si.ToString() -replace "`r`n", "`n"), (New-Object System.Text.UTF8Encoding($false)))
Ok "informations.txt ecrit"

Etape "4. Elements non pris en charge"
$nt = "$($parOrdre[35].ddl)"
$valeurs = [regex]::Matches($nt, '(\w+)=(\d+)')
$nonNuls = @($valeurs | Where-Object { $_.Groups[2].Value -ne '0' })
if ($valeurs.Count -eq 8 -and $nonNuls.Count -eq 0) { Ok "aucun objet hors du perimetre de l'extraction" }
else { Ko ("objets non pris en charge a examiner : " + (($nonNuls | ForEach-Object { $_.Value }) -join ', ')) }
foreach ($k in 30, 31, 32, 33) { $r = $parOrdre[$k]; if ($r) { Info "$($r.categorie) : $($r.nb)" } }

Etape "5. Objets attendus (presence seulement)"
$txt = [System.IO.File]::ReadAllText($fSql, [System.Text.Encoding]::UTF8)
$q = if ($sp -eq '') { 'public\.' } else { '(public\.)?' }
foreach ($t in 'orders','order_items','products','product_holds','order_status_history','invoices','invoice_counters','site_settings','admin_users') {
  $p = $txt -match "(?m)^CREATE TABLE $q$t \("; Info ("table {0,-22} : {1}" -f $t, $(if ($p) {'presente'} else {'ABSENTE'})) }
foreach ($t in 'is_admin','current_actor_email','admin_cancel_order','release_order_pieces','admin_confirm_transfer','create_transfer_order','issue_invoice_for_order','admin_relist_items') {
  $p = $txt -match "(?m)^CREATE OR REPLACE (FUNCTION|PROCEDURE) $q$t\("; Info ("fonction {0,-23} : {1}" -f $t, $(if ($p) {'presente'} else {'ABSENTE'})) }
$p = $txt -match "(?m)^CREATE TABLE $($q)payment_incidents \("; Info "payment_incidents (L6, non installe en production) : $(if ($p) {'PRESENTE (a signaler)'} else {'absente (attendu)'})"

Etape "6. Recherche de secrets (comptes et numeros de ligne seulement, jamais le contenu)"
$motifs = [ordered]@{
  'cle Stripe (sk_/rk_)' = '\b[sr]k_(live|test)_[A-Za-z0-9]{8,}'
  'secret webhook Stripe (whsec_)' = '\bwhsec_[A-Za-z0-9]{8,}'
  'cle Resend (re_)' = '\bre_[A-Za-z0-9]{16,}'
  'jeton JWT (eyJ...)' = 'eyJ[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{10,}'
  'en-tete Bearer avec valeur' = 'Bearer\s+[A-Za-z0-9._-]{12,}'
  'URL avec mot de passe' = '[a-z]+://[^\s/:@]+:[^\s/@]+@'
  'IBAN FR complet' = '\bFR\d{2}\s?(\d{4}\s?){5}\d{3}\b'
  'mot de passe en clair' = '(?i)passw(or)?d\s*(=|:=|:)\s*[''"][^''"]{4,}'
  'cle API generique' = '(?i)(api[_-]?key|secret[_-]?key|access[_-]?key)\s*(=|:=|:)\s*[''"][^''"]{8,}'
}
$trouve = 0
foreach ($fic in $fSql, $fInfo) {
  $ll = [System.IO.File]::ReadAllLines($fic, [System.Text.Encoding]::UTF8)
  foreach ($k in $motifs.Keys) {
    $num = @(for ($j = 0; $j -lt $ll.Count; $j++) { if ($ll[$j] -match $motifs[$k]) { $j + 1 } })
    if ($num.Count) { $trouve += $num.Count; Ko "$(Split-Path $fic -Leaf) : $k : $($num.Count) ligne(s), no $($num[0..9] -join ',')" }
  }
}
if ($trouve -eq 0) { Ok "aucun motif de secret detecte" }

Etape "7. Rangement et empreintes"
$nomCsv = "export-editeur-sql.csv"
if ($Essai) { Copy-Item -LiteralPath $Csv -Destination "$Dest\$nomCsv" } else { Move-Item -LiteralPath $Csv -Destination "$Dest\$nomCsv" }
Info "CSV $(if ($Essai) {'copie'} else {'deplace'}) dans le dossier de sortie (aucune copie ne reste dans Telechargements)"
foreach ($fic in Get-ChildItem $Dest -File) { $h = (Get-FileHash $fic.FullName -Algorithm SHA256).Hash; Info "$($fic.Name) : $($fic.Length) octets ; SHA-256 $h" }
$rapport.Add("anomalies=$ko")
[System.IO.File]::WriteAllLines("$Dest\controle.txt", [string[]]$rapport, (New-Object System.Text.UTF8Encoding($false)))
Write-Host ""
if ($ko) { Write-Host "TERMINE AVEC $ko ANOMALIE(S). Dossier : $Dest. Ne transmettez pas le contenu des fichiers ; signalez seulement les lignes KO a Claude." -ForegroundColor Red }
else { Write-Host "TERMINE : 0 anomalie. Dossier : $Dest" -ForegroundColor Green }
exit $ko
