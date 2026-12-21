<#
.SYNOPSIS
    Lanceur unique de la Phase C ETL (OLTP + CSV -> Staging -> DWH).
#>
param(
    [ValidateSet("Sql", "Ssis")]
    [string]$Mode = "Sql",
    [switch]$DeploySchema,
    [switch]$RunTests,
    [switch]$Incremental,
    [string]$SuffixeTest = ""
)

$ErrorActionPreference = "Stop"

$ScriptDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectRoot = Split-Path -Parent $ScriptDir

$ConfigLocal   = Join-Path $ScriptDir "config.local.ps1"
$ConfigExample = Join-Path $ScriptDir "config.example.ps1"

if (Test-Path $ConfigLocal) {
    . $ConfigLocal
    Write-Host "[CONFIG] Chargee depuis config.local.ps1"
} elseif (Test-Path $ConfigExample) {
    . $ConfigExample
    Write-Host "[CONFIG] config.local.ps1 absent -> chargee depuis config.example.ps1"
} else {
    throw "Aucun fichier de configuration trouve dans $ScriptDir"
}

$Serveur      = $EtlConfig.ServeurSQL
$BaseOLTP     = $EtlConfig.BaseOLTP
$BaseStaging  = if ($SuffixeTest) { "$($EtlConfig.BaseStaging)$SuffixeTest" } else { $EtlConfig.BaseStaging }
$BaseDWH      = if ($SuffixeTest) { "$($EtlConfig.BaseDWH)$SuffixeTest" } else { $EtlConfig.BaseDWH }
$CsvPath      = Join-Path $ProjectRoot $EtlConfig.CheminCSV
$ShaPath      = Join-Path $ProjectRoot $EtlConfig.CheminCSV_Sha256
$FenetreJ     = [int]$EtlConfig.FenetrePromoJ
$Reinit       = [int]$EtlConfig.AutoriserReinit

# 0. Verification des prerequis (sqlcmd, SQL Server >= 2016 / v13, CSV + SHA-256)
if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) {
    throw "Prerequis manquant : 'sqlcmd' introuvable dans le PATH."
}

function Get-LocalSqlInstances {
    $list = @()
    $regPaths = @(
        "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\SQL",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Microsoft SQL Server\Instance Names\SQL"
    )
    foreach ($rp in $regPaths) {
        if (Test-Path $rp) {
            $props = (Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue).PSObject.Properties |
                Where-Object { $_.Name -notmatch '^PS' }
            foreach ($p in $props) {
                if ($p.Name -eq "MSSQLSERVER") { $list += "localhost" }
                else { $list += "localhost\$($p.Name)" }
            }
        }
    }
    $list += @("localhost", ".", "(local)", "(localdb)\MSSQLLocalDB")
    # Deduplication insensible a la casse en conservant l'ordre
    $seen = @{}
    $unique = @()
    foreach ($item in $list) {
        $k = $item.ToLowerInvariant()
        if (-not $seen.ContainsKey($k)) {
            $seen[$k] = $true
            $unique += $item
        }
    }
    return $unique
}

function Test-SqlInstance {
    param([string]$ServerName, [string]$OltpDb)
    $q = "SET NOCOUNT ON; SELECT CAST(SERVERPROPERTY('ProductMajorVersion') AS INT), CASE WHEN DB_ID(N'$($OltpDb.Replace("'", "''"))') IS NULL THEN 0 ELSE 1 END;"
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = sqlcmd -S $ServerName -E -C -l 5 -h -1 -W -s "|" -Q $q 2>&1
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($exitCode -ne 0) {
        return [PSCustomObject]@{ Ok = $false; Major = 0; HasOltp = $false; Error = ($out -join " ") }
    }
    $line = $out | Where-Object { $_ -match '^\d+\|\d+$' } | Select-Object -First 1
    if (-not $line) {
        return [PSCustomObject]@{ Ok = $false; Major = 0; HasOltp = $false; Error = ($out -join " ") }
    }
    $parts = $line.Split("|")
    return [PSCustomObject]@{
        Ok      = $true
        Major   = [int]$parts[0]
        HasOltp = ([int]$parts[1] -eq 1)
        Error   = ""
    }
}

$majorVer = 0
$probe = Test-SqlInstance -ServerName $Serveur -OltpDb $BaseOLTP
if ($probe.Ok -and $probe.Major -ge 13 -and $probe.HasOltp) {
    $majorVer = $probe.Major
} else {
    # Auto-decouverte systematique si le serveur configure est inaccessible, trop ancien (< v13) ou sans base OLTP
    $candidates = Get-LocalSqlInstances | Where-Object { $_ -ne $Serveur }
    $bestFallback = $null
    $bestMajor = 0
    foreach ($cand in $candidates) {
        $p = Test-SqlInstance -ServerName $cand -OltpDb $BaseOLTP
        if ($p.Ok -and $p.Major -ge 13 -and $p.HasOltp) {
            Write-Host "[AUTO-DETECT] Instance retenue : '$cand' (SQL Server v$($p.Major), base '$BaseOLTP' trouvee)"
            $Serveur = $cand
            $majorVer = $p.Major
            break
        }
        if ($p.Ok -and $p.Major -ge 13 -and $null -eq $bestFallback) {
            $bestFallback = $cand
            $bestMajor = $p.Major
        }
    }
    if ($majorVer -eq 0) {
        if ($bestFallback) {
            $Serveur = $bestFallback
            $majorVer = $bestMajor
            Write-Host "[AUTO-DETECT] Instance compatible retenue : '$Serveur' (SQL Server v$majorVer) - les bases manquantes seront creees automatiquement."
        } elseif ($probe.Ok) {
            $majorVer = $probe.Major
        } else {
            throw "Aucune instance SQL Server locale joignable (serveur teste : '$Serveur'). Verifiez que le service SQL Server est demarre. Detail : $($probe.Error)"
        }
    }
}

if ($majorVer -lt 13) {
    Write-Host "[WARN] SQL Server v$majorVer detecte sur '$Serveur' (< v13 / 2016). Poursuite sans blocage, mais DROP TABLE IF EXISTS / CREATE OR ALTER peuvent echouer."
} else {
    Write-Host "[PREREQUIS] SQL Server v$majorVer OK sur '$Serveur' | Cibles : OLTP=$BaseOLTP, Staging=$BaseStaging, DWH=$BaseDWH"
}

if (-not (Test-Path $CsvPath)) {
    throw "Fichier CSV introuvable : $CsvPath"
}
if (Test-Path $ShaPath) {
    try {
        $expectedHash = (Get-Content $ShaPath -Raw).Trim().Split()[0].ToLower()
        $actualHash   = (Get-FileHash $CsvPath -Algorithm SHA256).Hash.ToLower()
        if ($expectedHash -ne $actualHash) {
            # Tolerance aux fins de ligne LF vs CRLF (ex: archive ZIP GitHub / clone multi-OS) sans modifier le fichier source
            # Normalisation strictement au niveau des octets pour preserver le BOM UTF-8 et l'encodage exact
            $rawBytes = [System.IO.File]::ReadAllBytes($CsvPath)
            $ms = New-Object System.IO.MemoryStream
            try {
                for ($i = 0; $i -lt $rawBytes.Length; $i++) {
                    $b = $rawBytes[$i]
                    if ($b -eq 10 -and ($i -eq 0 -or $rawBytes[$i - 1] -ne 13)) {
                        $ms.WriteByte(13)
                    }
                    $ms.WriteByte($b)
                }
                $crlfBytes = $ms.ToArray()
            } finally {
                $ms.Dispose()
            }
            $sha = [System.Security.Cryptography.SHA256]::Create()
            try {
                $crlfHash = ([System.BitConverter]::ToString($sha.ComputeHash($crlfBytes))).Replace("-", "").ToLower()
            } finally {
                $sha.Dispose()
            }
            if ($expectedHash -eq $crlfHash) {
                Write-Host "[SHA256] Empreinte CSV verifiee (fins de ligne LF normalisees -> CRLF) : $expectedHash"
            } else {
                Write-Host "[WARN] Empreinte SHA-256 CSV differente (attendue=$expectedHash, obtenue=$actualHash) - poursuite sans blocage."
            }
        } else {
            Write-Host "[SHA256] Empreinte CSV verifiee : $actualHash"
        }
    } catch {
        Write-Host "[WARN] Verification SHA-256 ignoree ($($_.Exception.Message)) - poursuite sans blocage."
    }
} else {
    Write-Host "[WARN] Fichier .sha256 absent - verification SHA-256 ignoree, poursuite sans blocage."
}

# Helper scalaire SQL sans erreur terminante PowerShell 5.1
function Get-SqlScalarInt {
    param([string]$Query)
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = sqlcmd -S $Serveur -E -C -l 10 -h -1 -W -Q "SET NOCOUNT ON; $Query" 2>&1
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($exitCode -ne 0) { return $null }
    $line = $out | Where-Object { $_ -match '^-?\d+$' } | Select-Object -First 1
    if ($null -eq $line) { return $null }
    return [int]$line
}

# Helper d'execution SQL avec substitution dynamique des noms de bases (support _TEST et chemins avec espaces)
function Invoke-SqlScriptFile {
    param([string]$FilePath)
    $raw = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8)
    if ($BaseOLTP -ne "Gr02_Ventes_OLTP")       { $raw = $raw.Replace("Gr02_Ventes_OLTP", $BaseOLTP) }
    if ($BaseStaging -ne "Gr02_Ventes_Staging") { $raw = $raw.Replace("Gr02_Ventes_Staging", $BaseStaging) }
    if ($BaseDWH -ne "Gr02_Ventes_DWH")         { $raw = $raw.Replace("Gr02_Ventes_DWH", $BaseDWH) }
    $tmp = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), ("bi_etl_" + [System.Guid]::NewGuid().ToString("N") + ".sql"))
    try {
        [System.IO.File]::WriteAllText($tmp, $raw, (New-Object System.Text.UTF8Encoding($true)))
        sqlcmd -S $Serveur -E -C -f 65001 -b -i $tmp
        if ($LASTEXITCODE -ne 0) { throw "Echec execution script SQL : $FilePath" }
    } finally {
        if (Test-Path $tmp) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
    }
}

# 0b. Initialisation automatique des prerequis Phase A (OLTP) et Phase B (DWH) s'ils manquent
$oltpEsc = $BaseOLTP.Replace("'", "''")
$oltpReady = Get-SqlScalarInt "SELECT CASE WHEN DB_ID(N'$oltpEsc') IS NULL OR OBJECT_ID(N'[$BaseOLTP].dbo.Ticket') IS NULL OR OBJECT_ID(N'[$BaseOLTP].dbo.LigneVente') IS NULL THEN 0 ELSE 1 END;"
if ($oltpReady -eq 0) {
    $oltpScript = Join-Path (Join-Path $ProjectRoot "Phase_A_OLTP") "01_creation_oltp.sql"
    if (Test-Path $oltpScript) {
        Write-Host "[AUTO-INIT] Base '$BaseOLTP' absente/incomplete -> execution automatique de 01_creation_oltp.sql sur '$Serveur'..."
        Invoke-SqlScriptFile -FilePath $oltpScript
    }
}
$tktCount = Get-SqlScalarInt "SELECT CASE WHEN DB_ID(N'$oltpEsc') IS NULL OR OBJECT_ID(N'[$BaseOLTP].dbo.Ticket') IS NULL THEN -1 ELSE (SELECT COUNT(*) FROM [$BaseOLTP].dbo.Ticket) END;"
if ($tktCount -eq 0) {
    $simPy = Join-Path (Join-Path $ProjectRoot "Phase_A_OLTP") "03_simulation_et_alimentation_oltp.py"
    $pyCmd = Get-Command python -ErrorAction SilentlyContinue
    if ($pyCmd -and (Test-Path $simPy)) {
        Write-Host "[AUTO-INIT] Base '$BaseOLTP' vide -> execution automatique de 03_simulation_et_alimentation_oltp.py..."
        & $pyCmd.Source $simPy --server $Serveur --database $BaseOLTP
        if ($LASTEXITCODE -ne 0) {
            throw "Echec alimentation OLTP (code $LASTEXITCODE). Verifiez Python (pip install -r requirements.txt) et les pilotes ODBC SQL Server."
        }
    } else {
        throw "Base '$BaseOLTP' vide et python introuvable : installez Python puis executez Phase_A_OLTP\03_simulation_et_alimentation_oltp.py --server `"$Serveur`"."
    }
}

$dwhEsc = $BaseDWH.Replace("'", "''")
$dwhReady = Get-SqlScalarInt "SELECT CASE WHEN DB_ID(N'$dwhEsc') IS NULL OR OBJECT_ID(N'[$BaseDWH].dbo.Dim_Date') IS NULL OR OBJECT_ID(N'[$BaseDWH].dbo.Fait_Ventes') IS NULL OR OBJECT_ID(N'[$BaseDWH].dbo.Fait_Applications_Promo') IS NULL THEN 0 ELSE 1 END;"
if ($dwhReady -eq 0 -or ($DeploySchema -and $SuffixeTest)) {
    $dwhScript = Join-Path (Join-Path $ProjectRoot "Phase_B_Entrepot") "05_creation_dwh.sql"
    if (Test-Path $dwhScript) {
        Write-Host "[AUTO-INIT] Base '$BaseDWH' absente/incomplete -> execution automatique de 05_creation_dwh.sql sur '$Serveur'..."
        Invoke-SqlScriptFile -FilePath $dwhScript
        if ($SuffixeTest) {
            sqlcmd -S $Serveur -E -C -b -Q "USE [$BaseDWH]; ALTER DATABASE SCOPED CONFIGURATION SET IDENTITY_CACHE = OFF;"
            if ($LASTEXITCODE -ne 0) { throw "Echec configuration IDENTITY_CACHE sur $BaseDWH" }
        }
    }
}

# 1. Deploiement automatique si -DeploySchema ou si les procedures Staging manquent encore
$stgEsc = $BaseStaging.Replace("'", "''")
$stgReady = Get-SqlScalarInt "SELECT CASE WHEN DB_ID(N'$stgEsc') IS NULL OR OBJECT_ID(N'[$BaseStaging].dbo.usp_Start_Run') IS NULL OR OBJECT_ID(N'[$BaseStaging].dbo.v_exposition_promos') IS NULL OR OBJECT_ID(N'[$BaseStaging].dbo.usp_Charger_Fait_Promos_Incremental') IS NULL THEN 0 ELSE 1 END;"
if ($DeploySchema -or $stgReady -eq 0) {
    if (-not $DeploySchema) {
        Write-Host "[AUTO-INIT] Schema/procedures '$BaseStaging' absents/incomplets -> deploiement automatique (07..13)..."
    }
    $scripts = @(
        "07_creation_staging.sql",
        "08_procedures_extraction.sql",
        "09_procedures_qualite.sql",
        "10_procedures_dimensions.sql",
        "11_procedures_faits.sql",
        "13_chargement_incremental.sql"
    )
    foreach ($s in $scripts) {
        $p = Join-Path $ScriptDir $s
        Write-Host "[SQL] Deploiement $s..."
        Invoke-SqlScriptFile -FilePath $p
    }
}

# 2. Mise a jour etl_config
$csvEsc = $CsvPath.Replace("'", "''")
$sqlCfg = @"
USE [$BaseStaging];
UPDATE dbo.etl_config SET valeur = N'$FenetreJ' WHERE cle = 'FENETRE_PROMO_JOURS';
MERGE dbo.etl_config AS t
USING (SELECT 'CHEMIN_CSV_RESOLU' AS cle, N'$csvEsc' AS val) AS s
ON t.cle = s.cle
WHEN MATCHED THEN UPDATE SET valeur = s.val
WHEN NOT MATCHED THEN INSERT (cle, valeur, description) VALUES (s.cle, s.val, N'Chemin absolu CSV resolu dynamiquement au runtime');
"@
sqlcmd -S $Serveur -E -C -f 65001 -b -Q $sqlCfg
if ($LASTEXITCODE -ne 0) { throw "Echec mise a jour etl_config" }

# Helper lecture CSV cote client (SqlBulkCopy, aucune dependance aux droits NTFS de SQL Server)
function Invoke-ClientCsvBulkCopy {
    param(
        [int]$RunId,
        [string]$TargetCsvPath = $CsvPath,
        [string]$TargetCsvLabel = $EtlConfig.CheminCSV
    )
    Add-Type -AssemblyName System.Data
    Add-Type -AssemblyName Microsoft.VisualBasic

    $dt = New-Object System.Data.DataTable
    $cols = @(
        @{Name="fichier_source";   Type=[string]},
        @{Name="date_chargement";  Type=[datetime]},
        @{Name="num_ligne";        Type=[int]},
        @{Name="run_id";           Type=[int]},
        @{Name="ref_application";  Type=[string]},
        @{Name="code_produit";     Type=[string]},
        @{Name="code_magasin";     Type=[string]},
        @{Name="date_application"; Type=[string]},
        @{Name="code_campagne";    Type=[string]},
        @{Name="type_promotion";   Type=[string]},
        @{Name="remise_pct";       Type=[string]},
        @{Name="budget_da";        Type=[string]}
    )
    foreach ($c in $cols) { [void]$dt.Columns.Add($c.Name, $c.Type) }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $nowUtc = [DateTime]::UtcNow
    $lineNum = 0
    $rawLines = [System.IO.File]::ReadAllLines($TargetCsvPath, [System.Text.Encoding]::UTF8)
    if ($rawLines.Length -gt 0) { $lineNum = 1 } # en-tete ignore (ligne physique 1)
    for ($i = 1; $i -lt $rawLines.Length; $i++) {
        $lineNum = $i + 1
        $rawLine = $rawLines[$i]
        if ([string]::IsNullOrWhiteSpace($rawLine)) {
            # Conserve la ligne vide en zone brute pour tracabilite/rejet explicite sans decaler num_ligne
            $fields = @("", "", "", "", "", "", "", "")
        } else {
            $sr = New-Object System.IO.StringReader($rawLine)
            $lineParser = New-Object Microsoft.VisualBasic.FileIO.TextFieldParser($sr)
            $lineParser.TextFieldType = [Microsoft.VisualBasic.FileIO.FieldType]::Delimited
            $lineParser.SetDelimiters(";")
            $lineParser.HasFieldsEnclosedInQuotes = $true
            $lineParser.TrimWhiteSpace = $false
            try {
                $fields = $lineParser.ReadFields()
            } finally {
                $lineParser.Close()
                $sr.Dispose()
            }
            if ($null -eq $fields -or $fields.Length -ne 8) {
                $cnt = if ($null -eq $fields) { 0 } else { $fields.Length }
                throw "Ligne CSV $lineNum invalide : $cnt colonnes au lieu de 8."
            }
        }
        $row = $dt.NewRow()
        $row["fichier_source"]   = $TargetCsvLabel
        $row["date_chargement"]  = $nowUtc
        $row["num_ligne"]        = $lineNum
        $row["run_id"]           = $RunId
        $row["ref_application"]  = $fields[0]
        $row["code_produit"]     = $fields[1]
        $row["code_magasin"]     = $fields[2]
        $row["date_application"] = $fields[3]
        $row["code_campagne"]    = $fields[4]
        $row["type_promotion"]   = $fields[5]
        $row["remise_pct"]       = $fields[6]
        $row["budget_da"]        = $fields[7]
        [void]$dt.Rows.Add($row)
    }

    $connStr = "Server=$Serveur;Database=$BaseStaging;Integrated Security=True;TrustServerCertificate=True;"
    $conn = New-Object System.Data.SqlClient.SqlConnection($connStr)
    $conn.Open()
    try {
        $cmdTrunc = $conn.CreateCommand()
        $cmdTrunc.CommandText = "TRUNCATE TABLE dbo.brut_csv_campagnes_promo;"
        [void]$cmdTrunc.ExecuteNonQuery()

        $bulk = New-Object System.Data.SqlClient.SqlBulkCopy($conn)
        $bulk.DestinationTableName = "dbo.brut_csv_campagnes_promo"
        $bulk.BulkCopyTimeout = 120
        foreach ($c in $cols) { [void]$bulk.ColumnMappings.Add($c.Name, $c.Name) }
        $bulk.WriteToServer($dt)
    } finally {
        $conn.Close()
    }
    $sw.Stop()
    $nb = $dt.Rows.Count
    $ms = [int]$sw.ElapsedMilliseconds
    $sqlLog = "USE [$BaseStaging]; EXEC dbo.usp_Log_Detail $RunId, N'EXTRACTION_CSV', N'brut_csv_campagnes_promo', N'CLIENT_SQLBULKCOPY_UTF8', $nb, $nb, 0, 0, 0, 0, $ms, 'SUCCES', N'Extraction CSV UTF-8 cote client (sans BULK INSERT serveur)';"
    sqlcmd -S $Serveur -E -C -f 65001 -b -Q $sqlLog
    if ($LASTEXITCODE -ne 0) { throw "Echec journalisation EXTRACTION_CSV" }
    Write-Host "[CSV] $nb lignes chargees cote client (SqlBulkCopy) en $ms ms."
}

# 3. Execution selon le mode choisi
if ($Mode -eq "Ssis") {
    $dtexec = Get-Command dtexec -ErrorAction SilentlyContinue
    if (-not $dtexec) {
        throw "dtexec introuvable. Utilisez Visual Studio (F5 sur Pkg_01 puis Pkg_02) ou relancez avec '-Mode Sql'."
    }
    $ssisDir = Join-Path $ScriptDir "Gr02_Projet_SSIS"
    if ($Incremental) {
        $deltaRel = "00_sources\campagnes_promo_delta.csv"
        $deltaAbs = Join-Path $ProjectRoot $deltaRel
        if (-not (Test-Path $deltaAbs)) { throw "Fichier CSV Delta introuvable : $deltaAbs" }
        $p3 = Join-Path $ssisDir "Pkg_03_Incremental_DWH.dtsx"
        Write-Host "[SSIS] Execution incrementale (Pkg_03_Incremental_DWH) via dtexec..."
        dtexec /F $p3 /SET "\Package.Variables[`$Package::ServeurSQL];$Serveur" /SET "\Package.Variables[`$Package::BaseStaging];$BaseStaging" /SET "\Package.Variables[`$Package::CheminCSVDelta];$deltaAbs"
        if ($LASTEXITCODE -ne 0) {
            throw "Echec dtexec sur Pkg_03 (code $LASTEXITCODE)."
        }
    } else {
        $p1 = Join-Path $ssisDir "Pkg_01_Sources_Staging.dtsx"
        $p2 = Join-Path $ssisDir "Pkg_02_Staging_DWH.dtsx"
        Write-Host "[SSIS] Tentative d'execution via dtexec..."
        dtexec /F $p1 /SET "\Package.Variables[`$Package::ServeurSQL];$Serveur" /SET "\Package.Variables[`$Package::BaseOLTP];$BaseOLTP" /SET "\Package.Variables[`$Package::BaseStaging];$BaseStaging" /SET "\Package.Variables[`$Package::CheminCSV];$CsvPath"
        if ($LASTEXITCODE -ne 0) {
            throw "Echec dtexec sur Pkg_01 (code $LASTEXITCODE). Si l'erreur est 0xC000F427 (runtime SSIS autonome absent pour Data Flows), executez Pkg_01 et Pkg_02 par F5 dans Visual Studio ou utilisez '-Mode Sql'."
        }
        dtexec /F $p2 /SET "\Package.Variables[`$Package::ServeurSQL];$Serveur" /SET "\Package.Variables[`$Package::BaseStaging];$BaseStaging" /SET "\Package.Variables[`$Package::BaseDWH];$BaseDWH" /SET "\Package.Variables[`$Package::AutoriserReinit];$Reinit"
        if ($LASTEXITCODE -ne 0) {
            throw "Echec dtexec sur Pkg_02 (code $LASTEXITCODE)."
        }
    }
} elseif ($Incremental) {
    $deltaRel = "00_sources\campagnes_promo_delta.csv"
    $deltaAbs = Join-Path $ProjectRoot $deltaRel
    if (-not (Test-Path $deltaAbs)) { throw "Fichier CSV Delta introuvable : $deltaAbs" }
    Write-Host "[ETL-INC] Demarrage du chargement incremental CSV Delta ($deltaRel)..."
    $ridOut = sqlcmd -S $Serveur -E -C -f 65001 -h -1 -W -Q "SET NOCOUNT ON; USE [$BaseStaging]; DECLARE @rid INT; EXEC dbo.usp_Start_Run @parametres = N'mode=Sql_Incremental; csv_delta=$deltaRel; base_dwh=$BaseDWH', @run_id = @rid OUTPUT; SELECT @rid;"
    if ($LASTEXITCODE -ne 0) { throw "Echec usp_Start_Run" }
    $rid = [int]($ridOut | Where-Object { $_ -match '^\d+$' } | Select-Object -First 1)
    Write-Host "[ETL-INC] RunId = $rid"

    try {
        sqlcmd -S $Serveur -E -C -f 65001 -b -Q "USE [$BaseStaging]; EXEC dbo.usp_Vider_Brut_CSV_Delta;"
        if ($LASTEXITCODE -ne 0) { throw "Echec usp_Vider_Brut_CSV_Delta" }

        Invoke-ClientCsvBulkCopy -RunId $rid -TargetCsvPath $deltaAbs -TargetCsvLabel $deltaRel

        $sqlInc = @"
USE [$BaseStaging];
EXEC dbo.usp_Qualite_CSV_Vers_Propre @run_id = $rid, @mode_incremental = 1;
EXEC dbo.usp_Charger_Fait_Promos_Incremental @run_id = $rid;
EXEC dbo.usp_End_Run @run_id = $rid, @statut = 'SUCCES';
"@
        sqlcmd -S $Serveur -E -C -f 65001 -b -Q $sqlInc
        if ($LASTEXITCODE -ne 0) { throw "Echec chargement incremental CSV Delta" }
        Write-Host "[ETL-INC] Chargement incremental termine avec succes (RunId=$rid)."
    } catch {
        $errEsc = $_.Exception.Message.Replace("'", "''")
        sqlcmd -S $Serveur -E -C -f 65001 -Q "USE [$BaseStaging]; EXEC dbo.usp_End_Run @run_id = $rid, @statut = 'ECHEC', @message_erreur = N'$errEsc';" | Out-Null
        throw
    }
} else {
    Write-Host "[ETL] Demarrage du run en mode Sql (lecture CSV cote client + procedures T-SQL)..."
    $ridOut = sqlcmd -S $Serveur -E -C -f 65001 -h -1 -W -Q "SET NOCOUNT ON; USE [$BaseStaging]; DECLARE @rid INT; EXEC dbo.usp_Start_Run @parametres = N'mode=Sql; base_oltp=$BaseOLTP; base_dwh=$BaseDWH; autoriser_reinit=$Reinit', @run_id = @rid OUTPUT; SELECT @rid;"
    if ($LASTEXITCODE -ne 0) { throw "Echec usp_Start_Run" }
    $rid = [int]($ridOut | Where-Object { $_ -match '^\d+$' } | Select-Object -First 1)
    Write-Host "[ETL] RunId = $rid"

    try {
        $sqlOltp = "USE [$BaseStaging]; EXEC dbo.usp_Extraire_OLTP_Vers_Brut @run_id = $rid, @base_oltp = N'$BaseOLTP';"
        sqlcmd -S $Serveur -E -C -f 65001 -b -Q $sqlOltp
        if ($LASTEXITCODE -ne 0) { throw "Echec usp_Extraire_OLTP_Vers_Brut" }

        Invoke-ClientCsvBulkCopy -RunId $rid

        $sqlRest = @"
USE [$BaseStaging];
EXEC dbo.usp_Qualite_OLTP_Vers_Propre @run_id = $rid;
EXEC dbo.usp_Qualite_CSV_Vers_Propre  @run_id = $rid;
EXEC dbo.usp_Vider_DWH @run_id = $rid, @autoriser_reinit = $Reinit;
EXEC dbo.usp_Charger_Dimensions @run_id = $rid;
EXEC dbo.usp_Charger_Fait_Ventes @run_id = $rid;
EXEC dbo.usp_Charger_Fait_Promos @run_id = $rid;
EXEC dbo.usp_Recalculer_RFM_Clients @run_id = $rid;
EXEC dbo.usp_Reconciliation_Fin_Run @run_id = $rid;
EXEC dbo.usp_End_Run @run_id = $rid, @statut = 'SUCCES';
"@
        sqlcmd -S $Serveur -E -C -f 65001 -b -Q $sqlRest
        if ($LASTEXITCODE -ne 0) { throw "Echec etapes Qualite/DWH/Reconciliation" }
        Write-Host "[ETL] Execution terminee avec succes (RunId=$rid)."
    } catch {
        $errEsc = $_.Exception.Message.Replace("'", "''")
        sqlcmd -S $Serveur -E -C -f 65001 -Q "USE [$BaseStaging]; EXEC dbo.usp_End_Run @run_id = $rid, @statut = 'ECHEC', @message_erreur = N'$errEsc';" | Out-Null
        throw
    }
}

# 4. Tests assertifs optionnels
if ($RunTests) {
    $testScript = Join-Path $ScriptDir "12_tests_assertifs_etl.sql"
    Write-Host "[TESTS] Execution des tests assertifs..."
    Invoke-SqlScriptFile -FilePath $testScript
}
