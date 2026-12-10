#requires -Version 5.1
#requires -RunAsAdministrator
$ErrorActionPreference = "Stop"

$Id = "Oracle.VirtualBox"
$VcId = "Microsoft.VCRedist.2015+.x64"
$TempDir = Join-Path $env:TEMP "VirtualBox-WebInstall"
$File = Join-Path $TempDir "Oracle_VirtualBox_Extension_Pack.vbox-extpack"
$InputFile = Join-Path $TempDir "license-input.txt"
$LogFile = Join-Path $TempDir "install.log"

New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
Start-Transcript -Path $LogFile -Append | Out-Null

function Invoke-Winget {
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [Parameter(Mandatory)][string]$Step
    )

    & winget @Arguments
    $code = $LASTEXITCODE

    # Winget/MSI may request a reboot after a successful installation.
    if ($code -notin @(0, 3010)) {
        throw "$Step falhou. Código de saída: $code"
    }
}

try {
    Write-Host "`n[1/5] Verificando Winget..." -ForegroundColor Cyan
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        throw "Winget não encontrado. Atualize/instale o App Installer pela Microsoft Store."
    }

    Write-Host "`n[2/5] Instalando dependência Microsoft Visual C++..." -ForegroundColor Cyan
    Invoke-Winget -Arguments @(
        "install", "--id", $VcId, "-e", "--silent",
        "--accept-package-agreements", "--accept-source-agreements"
    ) -Step "Instalação do Visual C++ Redistributable"

    Write-Host "`n[3/5] Instalando/atualizando Oracle VirtualBox..." -ForegroundColor Cyan
    Invoke-Winget -Arguments @(
        "install", "--id", $Id, "-e", "--silent",
        "--accept-package-agreements", "--accept-source-agreements"
    ) -Step "Instalação do VirtualBox"

    Write-Host "`nLocalizando VBoxManage..." -ForegroundColor Cyan
    $VBox = Join-Path $env:ProgramFiles "Oracle\VirtualBox\VBoxManage.exe"

    if (-not (Test-Path $VBox)) {
        $candidateRoots = @(
            (Join-Path $env:ProgramFiles "Oracle"),
            (Join-Path ${env:ProgramFiles(x86)} "Oracle")
        ) | Where-Object { $_ -and (Test-Path $_) }

        $found = foreach ($root in $candidateRoots) {
            Get-ChildItem -Path $root -Filter "VBoxManage.exe" -File -Recurse -ErrorAction SilentlyContinue
        } | Select-Object -First 1

        if ($found) {
            $VBox = $found.FullName
        }
    }

    if (-not (Test-Path $VBox)) {
        throw "VBoxManage.exe não foi encontrado após a instalação."
    }

    $GUI = Join-Path (Split-Path $VBox) "VirtualBox.exe"
    if (-not (Test-Path $GUI)) {
        throw "VirtualBox.exe não foi encontrado em $(Split-Path $VBox)."
    }

    $Info = (& $VBox --version 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or -not $Info) {
        throw "Não foi possível consultar a versão do VirtualBox."
    }

    # VBoxManage --version returns e.g. 7.1.6r167084.
    $Version = [regex]::Match($Info, '^\d+\.\d+\.\d+').Value
    if (-not $Version) {
        throw "Não foi possível interpretar a versão: $Info"
    }

    Write-Host "VirtualBox instalado: $Info" -ForegroundColor Green

    Write-Host "`n[4/5] Baixando Extension Pack $Version..." -ForegroundColor Cyan
    $Url = "https://download.virtualbox.org/virtualbox/$Version/Oracle_VirtualBox_Extension_Pack-$Version.vbox-extpack"
    Invoke-WebRequest -Uri $Url -OutFile $File

    if (-not (Test-Path $File) -or (Get-Item $File).Length -lt 1MB) {
        throw "Download do Extension Pack incompleto ou inválido."
    }

    Write-Host "`nEnviando 'y' + Enter para aceitar a licença PUEL..." -ForegroundColor Yellow
    [System.IO.File]::WriteAllText($InputFile, "y`r`n", [System.Text.Encoding]::ASCII)

    $install = Start-Process -FilePath $VBox `
        -ArgumentList @("extpack", "install", "--replace", "`"$File`"") `
        -RedirectStandardInput $InputFile `
        -NoNewWindow -Wait -PassThru

    if ($install.ExitCode -ne 0) {
        throw "Instalação do Extension Pack falhou. Código: $($install.ExitCode)"
    }

    Write-Host "`n[5/5] Conferindo Extension Pack..." -ForegroundColor Cyan
    $packs = & $VBox list extpacks 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Não foi possível consultar os Extension Packs."
    }

    $packs | ForEach-Object { Write-Host $_ }

    if ($packs -notmatch [regex]::Escape($Version)) {
        throw "A versão $Version do Extension Pack não foi confirmada na listagem."
    }

    Remove-Item $File, $InputFile -Force -ErrorAction SilentlyContinue

    Write-Host "`nInstalação concluída. Abrindo VirtualBox..." -ForegroundColor Green
    Start-Process -FilePath $GUI

    Write-Host "Log salvo em: $LogFile" -ForegroundColor DarkGray
}
catch {
    Write-Host "`nERRO: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Log: $LogFile" -ForegroundColor Yellow
    throw
}
finally {
    Stop-Transcript | Out-Null
}
