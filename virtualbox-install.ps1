# VirtualBox + Extension Pack installer
# Compatible with Windows PowerShell 5.1 and PowerShell 7+
# Intended for remote execution:
# irm https://lgafortech.com.br/virtualbox-install.ps1 | iex

$ErrorActionPreference = "Stop"

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
$VirtualBoxId = "Oracle.VirtualBox"
$VCRedistId   = "Microsoft.VCRedist.2015+.x64"

$WorkDir    = Join-Path $env:TEMP "VirtualBox-WebInstall"
$ExtPackFile = Join-Path $WorkDir "Oracle_VirtualBox_Extension_Pack.vbox-extpack"
$LogFile     = Join-Path $WorkDir "install.log"

$VmName   = "XP-Campo"
$DriveId  = "1KFUudOen3oyje3N5pzplyMQqqVW2yCSF"
$VdiUrl   = "https://drive.usercontent.google.com/download?id=$DriveId&export=download&confirm=t"
$VmFolder = Join-Path $HOME "VirtualBox VMs"
$VdiFile  = Join-Path $VmFolder "$VmName\xp.vdi"

$TranscriptStarted = $false

try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

$IcoWait = [char]::ConvertFromUtf32(0x23F3)
$IcoGear = [char]::ConvertFromUtf32(0x2699)
$IcoDisk = [char]::ConvertFromUtf32(0x1F4BD)
$IcoPc   = [char]::ConvertFromUtf32(0x1F4BB)
$IcoGo   = [char]::ConvertFromUtf32(0x1F680)

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Write-Step {
    param([Parameter(Mandatory)][string]$Message)
    Write-Host "`n=== $Message ===" -ForegroundColor Cyan
}

function Test-Administrator {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-WingetInstall {
    param(
        [Parameter(Mandatory)][string]$PackageId,
        [Parameter(Mandatory)][string]$Description
    )

    $wingetArgs = @(
        "install",
        "--id", $PackageId,
        "--exact",
        "--silent",
        "--accept-package-agreements",
        "--accept-source-agreements"
    )

    Write-Host "Executando: winget $($wingetArgs -join ' ')" -ForegroundColor DarkGray
    & winget.exe @wingetArgs
    $exitCode = $LASTEXITCODE

    # 0 = sucesso; 3010 = sucesso com reinicialização necessária.
    # 0x8A15002B (-1978335189) = pacote já instalado e sem atualização aplicável.
    # Nesse caso, não há falha: o componente já está presente no Windows.
    if ($exitCode -eq -1978335189) {
        Write-Host "$Description já está instalado e não há atualização disponível. Continuando." -ForegroundColor Green
        return
    }

    if ($exitCode -notin @(0, 3010)) {
        throw "$Description falhou. Código de saída do Winget: $exitCode"
    }

    if ($exitCode -eq 3010) {
        Write-Warning "$Description foi instalada, mas o Windows solicitou reinicialização."
    }
}

function Find-VBoxManage {
    $knownPaths = @(
        (Join-Path $env:ProgramFiles "Oracle\VirtualBox\VBoxManage.exe"),
        (Join-Path ${env:ProgramFiles(x86)} "Oracle\VirtualBox\VBoxManage.exe")
    )

    foreach ($path in $knownPaths) {
        if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
            return $path
        }
    }

    $searchRoots = @(
        (Join-Path $env:ProgramFiles "Oracle"),
        (Join-Path ${env:ProgramFiles(x86)} "Oracle")
    )

    foreach ($root in $searchRoots) {
        if ($root -and (Test-Path -LiteralPath $root -PathType Container)) {
            $match = Get-ChildItem -LiteralPath $root `
                -Filter "VBoxManage.exe" `
                -File `
                -Recurse `
                -ErrorAction SilentlyContinue |
                Select-Object -First 1

            if ($match) {
                return $match.FullName
            }
        }
    }

    return $null
}

function Invoke-VBox {
    & $VBoxManage @args
    if ($LASTEXITCODE -ne 0) { throw "VBoxManage falhou: $args" }
}

# Serve para VDI criado pelo VirtualBox ou pelo qemu-img
function Test-Vdi {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $header = Get-Content -LiteralPath $Path -TotalCount 1
    return [bool]($header -match "Disk Image >>>")
}

function Install-XpVm {
    New-Item -ItemType Directory -Path (Split-Path -Parent $VdiFile) -Force | Out-Null

    if ((& $VBoxManage list runningvms) -match "`"$VmName`"") {
        Write-Host "A VM $VmName ja esta em execucao." -ForegroundColor Green
        return
    }

    # VDI: usa o que ja existe, senao baixa (retoma download interrompido)
    if (Test-Vdi $VdiFile) {
        Write-Host "VDI ja baixado: $VdiFile" -ForegroundColor Green
    }
    else {
        $part = "$VdiFile.part"
        if (Test-Path -LiteralPath $VdiFile) { Remove-Item -LiteralPath $VdiFile -Force }

        Write-Host "BAIXANDO DISCO DO XP... $IcoDisk" -ForegroundColor Cyan
        & curl.exe -L --fail --retry 5 -C - -o $part $VdiUrl
        if ($LASTEXITCODE -ne 0) { throw "Download do VDI falhou. Execute de novo para continuar." }

        if (-not (Test-Vdi $part)) {
            Remove-Item -LiteralPath $part -Force
            throw "O arquivo baixado nao e um VDI. Confira o compartilhamento do Drive."
        }
        Move-Item -LiteralPath $part -Destination $VdiFile
    }

    if (-not ((& $VBoxManage list vms) -match "`"$VmName`"")) {
        Write-Host "CRIANDO A VM... $IcoPc" -ForegroundColor Cyan
        Invoke-VBox createvm --name $VmName --ostype WindowsXP --basefolder $VmFolder --register
        Invoke-VBox modifyvm $VmName --memory 512 --vram 32 --graphicscontroller vboxvga `
            --ioapic on --usb-ohci on --usb-ehci on --nic1 nat --nic-type1 Am79C973
    }

    $info = & $VBoxManage showvminfo $VmName --machinereadable
    if (-not ($info -match '^storagecontrollername\d+="IDE"')) {
        Invoke-VBox storagectl $VmName --name IDE --add ide --controller PIIX4
    }
    if (-not ($info -match '^"IDE-0-0"=".+\.vdi"')) {
        Invoke-VBox storageattach $VmName --storagectl IDE --port 0 --device 0 --type hdd --medium $VdiFile
    }

    Write-Host "INICIANDO O XP... $IcoGo" -ForegroundColor Cyan
    Invoke-VBox startvm $VmName --type gui
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
$Title = "SCRIPT WINXP VIRTUALBOX R$([char]0x00C1)DIO - Contribui$([char]0x00E7)$([char]0x00E3)o Guilherme Almeida Uberl$([char]0x00E2)ndia"
$Line  = "=" * ($Title.Length + 4)
Write-Host "`n$Line" -ForegroundColor Yellow
Write-Host "  $Title" -ForegroundColor Yellow
Write-Host "$Line`n" -ForegroundColor Yellow

try {
    if (-not (Test-Administrator)) {
        throw "Abra o PowerShell como Administrador e execute novamente."
    }

    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
    Start-Transcript -Path $LogFile -Append | Out-Null
    $TranscriptStarted = $true

    Write-Host "Instalador remoto do Oracle VirtualBox" -ForegroundColor Green
    Write-Host "Log: $LogFile" -ForegroundColor DarkGray

    Write-Step "1/6 - VERIFICANDO REQUISITOS... $IcoWait"

    $wingetCommand = Get-Command "winget.exe" -ErrorAction SilentlyContinue
    if (-not $wingetCommand) {
        throw "Winget não encontrado. Instale/atualize o App Installer pela Microsoft Store."
    }

    # TLS 1.2 para compatibilidade com Windows PowerShell 5.1.
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    }
    catch {
        Write-Warning "Não foi possível ajustar TLS 1.2 explicitamente: $($_.Exception.Message)"
    }

    Write-Step "2/6 - BAIXANDO E INSTALANDO VISUAL C++... $IcoWait"
    Invoke-WingetInstall -PackageId $VCRedistId -Description "Microsoft Visual C++ Redistributable"

    Write-Step "3/6 - BAIXANDO E INSTALANDO VIRTUALBOX... $IcoWait"
    Invoke-WingetInstall -PackageId $VirtualBoxId -Description "Oracle VirtualBox"

    Write-Host "`nLocalizando VBoxManage.exe..." -ForegroundColor Cyan
    $VBoxManage = Find-VBoxManage

    if (-not $VBoxManage) {
        throw "VBoxManage.exe não foi encontrado. Verifique a instalação do VirtualBox e se há reinicialização pendente."
    }

    $VirtualBoxExe = Join-Path (Split-Path -Parent $VBoxManage) "VirtualBox.exe"
    if (-not (Test-Path -LiteralPath $VirtualBoxExe -PathType Leaf)) {
        throw "VirtualBox.exe não foi encontrado em: $(Split-Path -Parent $VBoxManage)"
    }

    $versionOutput = (& $VBoxManage --version 2>&1 | Out-String).Trim()
    $versionExitCode = $LASTEXITCODE

    if ($versionExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($versionOutput)) {
        throw "Não foi possível consultar a versão do VirtualBox. Saída: $versionOutput"
    }

    # Exemplo: 7.1.6r167084 -> 7.1.6
    $Version = [regex]::Match($versionOutput, '^\d+\.\d+\.\d+').Value
    if (-not $Version) {
        throw "Não foi possível interpretar a versão retornada pelo VBoxManage: $versionOutput"
    }

    Write-Host "VirtualBox detectado: $versionOutput" -ForegroundColor Green

    Write-Step "4/6 - BAIXANDO EXTENSION PACK $Version... $IcoWait"

    $ExtensionPackUrl = "https://download.virtualbox.org/virtualbox/$Version/Oracle_VirtualBox_Extension_Pack-$Version.vbox-extpack"

    if (Test-Path -LiteralPath $ExtPackFile) {
        Remove-Item -LiteralPath $ExtPackFile -Force
    }

    Invoke-WebRequest -Uri $ExtensionPackUrl `
        -OutFile $ExtPackFile `
        -UseBasicParsing

    if (-not (Test-Path -LiteralPath $ExtPackFile -PathType Leaf)) {
        throw "O arquivo do Extension Pack não foi criado."
    }

    $downloadedFile = Get-Item -LiteralPath $ExtPackFile
    if ($downloadedFile.Length -lt 1MB) {
        throw "Download do Extension Pack incompleto ou inválido ($($downloadedFile.Length) bytes)."
    }

    Write-Host "INSTALANDO EXTENSION PACK... $IcoGear" -ForegroundColor Cyan

    # Envia literalmente "y" seguido de Enter para o prompt de licença.
    Write-Host "Aceitando a licença PUEL com y + Enter..." -ForegroundColor Yellow

    # .NET Process é usado aqui para redirecionar stdin também no Windows
    # PowerShell 5.1 (Start-Process não oferece esse parâmetro em todas as versões).
    $processInfo = New-Object System.Diagnostics.ProcessStartInfo
    $processInfo.FileName = $VBoxManage
    $processInfo.Arguments = 'extpack install --replace "' + $ExtPackFile + '"'
    $processInfo.UseShellExecute = $false
    $processInfo.RedirectStandardInput = $true
    $processInfo.CreateNoWindow = $false

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $processInfo

    if (-not $process.Start()) {
        throw "Não foi possível iniciar o instalador do Extension Pack."
    }

    # Entrega y + Enter ao prompt de licença e fecha a entrada padrão.
    $process.StandardInput.WriteLine("y")
    $process.StandardInput.Close()
    $process.WaitForExit()

    if ($process.ExitCode -ne 0) {
        throw "A instalação do Extension Pack falhou. Código de saída: $($process.ExitCode)"
    }

    Write-Step "5/6 - VALIDANDO INSTALAÇÃO... $IcoWait"

    $extensionPacks = & $VBoxManage list extpacks 2>&1
    $listExitCode = $LASTEXITCODE

    if ($listExitCode -ne 0) {
        throw "Não foi possível consultar os Extension Packs instalados."
    }

    $extensionPacks | ForEach-Object { Write-Host $_ }

    $packText = $extensionPacks -join "`n"
    if ($packText -notmatch [regex]::Escape($Version)) {
        throw "O Extension Pack $Version não foi confirmado na listagem do VirtualBox."
    }

    Remove-Item -LiteralPath $ExtPackFile -Force -ErrorAction SilentlyContinue

    Write-Step "6/6 - PREPARANDO A VM $VmName... $IcoPc"
    Install-XpVm

    Write-Host "`nInstalação concluída com sucesso!" -ForegroundColor Green
    Write-Host "VirtualBox: $versionOutput" -ForegroundColor Green
    Write-Host "Extension Pack: $Version" -ForegroundColor Green
    Write-Host "Abrindo VirtualBox..." -ForegroundColor Cyan

    Start-Process -FilePath $VirtualBoxExe
}
catch {
    Write-Host "`nERRO: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Consulte o log: $LogFile" -ForegroundColor Yellow
    throw
}
finally {
    if ($TranscriptStarted) {
        Stop-Transcript | Out-Null
    }
}
