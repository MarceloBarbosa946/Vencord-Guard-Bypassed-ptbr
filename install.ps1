# ──────────────────────────────────────────────────────────────────────────────
#  Instalador do Vencord + VideoGuardBypasser (Windows PowerShell / PowerShell 7)
#  Autor: Caio Stoduto
#  Repositório: https://github.com/caiostoduto/VideoGuardBypasser
#
#  Uso:
#    .\install.ps1 [-VencordDir PATH] [-Help | --help]
# ──────────────────────────────────────────────────────────────────────────────
param(
    [string]$VencordDir = '',
    [Alias('h')]
    [switch]$Help,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs = @()
)

if ($ExtraArgs -contains '--help' -or $ExtraArgs -contains '-?' -or $ExtraArgs -contains '/?') {
    $Help = $true
}

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

$ReleaseTag   = 'v1.0.3'
$Author       = 'Caio Stoduto'
$RepoUrl      = 'https://github.com/caiostoduto/VideoGuardBypasser'
$IssuesUrl    = "$RepoUrl/issues"
$VencordRepo          = 'https://github.com/Vendicated/Vencord.git'
$VencordInstallerBase = 'https://github.com/Vencord/Installer/releases/latest/download'
$PluginName           = 'videoGuardBypasser'
$PluginUrl    = 'https://github.com/caiostoduto/VideoGuardBypasser/releases/download/v1.0.3/vencord-index.ts'
$PluginSha256 = '5de3728f96b3e0334121d63d4f4c1937d2c66f509c16e4a481428161d751cd93'
$DocsUrl      = 'https://docs.vencord.dev/installing/#installing-your-custom-build'

if (-not $VencordDir) {
    $defaultVencordDir = Join-Path $HOME 'Vencord'
    Write-Host ''
    $directoryInput = Read-Host "Diretório para instalar o Vencord [$defaultVencordDir] (só aperta Enter aí, plz)"
    $VencordDir = if ([string]::IsNullOrWhiteSpace($directoryInput)) { $defaultVencordDir } else { $directoryInput.Trim() }
}
$VencordDir = [IO.Path]::GetFullPath($VencordDir)

# ── Idioma e estado ──────────────────────────────────────────────────────────
function T([string]$En, [string]$Pt) { $Pt }

# Mutable state lives in one hashtable so nothing leaks into the caller's session
$S = @{
    Interactive = $false
    PnpmCmd     = $null
    ReqNode     = '22.0.0'
    ReqPnpm     = ''
    Finished    = $false
}
try { $S.Interactive = (-not [Console]::IsOutputRedirected) -and ([Console]::WindowWidth -gt 0) } catch {}

$InstallerDir = Join-Path $env:LOCALAPPDATA 'vencord-installer'
$PnpmHome     = Join-Path $InstallerDir 'pnpm'
$LocalPnpmExe = Join-Path $PnpmHome 'node_modules\pnpm\pnpm.exe'
$LocalPnpmCmd = Join-Path $PnpmHome 'node_modules\.bin\pnpm.cmd'

# ── Output & interaction helpers ──────────────────────────────────────────────
function Write-Line([string]$Symbol, [ConsoleColor]$Color, [string]$Text, [string]$Note = '') {
    Write-Host -NoNewline '  '
    Write-Host -NoNewline $Symbol -ForegroundColor $Color
    Write-Host -NoNewline " $Text"
    if ($Note) { Write-Host -NoNewline " ($Note)" -ForegroundColor DarkGray }
    Write-Host ''
}
function Write-Info([string]$Text) { Write-Line '●' Blue $Text }
function Write-Ok([string]$Text, [string]$Note = '') { Write-Line '✔' Green $Text $Note }
function Write-Warn([string]$Text, [string]$Note = '') { Write-Line '!' Yellow $Text $Note }
function Write-Fail([string]$Text) { Write-Line '✖' Red $Text }
function Write-Hint([string]$Text) {
    Write-Host -NoNewline '    → ' -ForegroundColor DarkGray
    $parts = [regex]::Split($Text, '(https://[^\s),]*[^\s).,)])')
    foreach ($part in $parts) {
        if ($part -match '^https://') {
            Write-Host -NoNewline $part -ForegroundColor Blue
        } elseif ($part) {
            Write-Host -NoNewline $part
        }
    }
    Write-Host ''
}
function Write-Cancelled([string]$Text) { Write-Line '!' Red $Text }

function Stop-Install([string]$Text, [string]$Hint = '') {
    Write-Fail $Text
    if ($Hint) { Write-Hint $Hint }
    Write-Host ("    " + (T 'Need help?' 'Precisa de ajuda?') + " $IssuesUrl") -ForegroundColor DarkGray
    Write-Host ''
    $S.Finished = $true
    $global:LASTEXITCODE = 1
    throw 'VG_ABORT'
}
function Stop-Cancelled([string]$Text) {
    Write-Cancelled $Text
    $S.Finished = $true
    $global:LASTEXITCODE = 1
    throw 'VG_ABORT'
}

function Write-Section([string]$Step, [string]$Text, [string]$Suffix = '') {
    Write-Host ''
    Write-Host -NoNewline "[$Step] " -ForegroundColor Magenta
    Write-Host -NoNewline $Text -ForegroundColor White
    if ($Suffix) { Write-Host -NoNewline "  $Suffix" -ForegroundColor DarkGray }
    Write-Host ''
}

function Clear-Line {
    if (-not $S.Interactive) { return }
    try {
        $w = [Console]::WindowWidth
        Write-Host -NoNewline ("`r" + (' ' * [Math]::Max(1, $w - 1)) + "`r")
    } catch { Write-Host -NoNewline "`r" }
}

function Show-Banner {
    $hasTag   = $ReleaseTag -and -not $ReleaseTag.StartsWith('__')
    $subtitle = (T 'Automatic installer' 'Instalador automático') + '  ·  ' + (T 'by' 'por') + " $Author"

    Write-Host ''
    Write-Host '         ✦' -ForegroundColor Cyan

    Write-Host -NoNewline '       ·   ·   ' -ForegroundColor DarkGray
    Write-Host -NoNewline '✧' -ForegroundColor Magenta
    Write-Host -NoNewline '    '
    Write-Host -NoNewline 'Vencord  ×  VideoGuardBypasser' -ForegroundColor Cyan
    if ($hasTag) { Write-Host -NoNewline "  ($ReleaseTag)" -ForegroundColor DarkGray }
    Write-Host ''

    Write-Host -NoNewline '      '
    Write-Host -NoNewline '✦' -ForegroundColor Magenta
    Write-Host -NoNewline '  ·  ' -ForegroundColor DarkGray
    Write-Host -NoNewline '✦' -ForegroundColor Cyan
    Write-Host "       $subtitle" -ForegroundColor DarkGray

    Write-Host -NoNewline '         ·   ·      ' -ForegroundColor DarkGray
    Write-Host $RepoUrl -ForegroundColor Blue

    Write-Host -NoNewline '       '
    Write-Host -NoNewline '✧' -ForegroundColor Yellow
    Write-Host '   ˚' -ForegroundColor DarkGray
    Write-Host ''
}

function Show-Help {
    Show-Banner
    Write-Host (T 'Usage:' 'Uso:') -ForegroundColor White
    Write-Host '  .\install.ps1 [-VencordDir PATH] [-Help | --help]'
    Write-Host ''
    Write-Host (T 'Options:' 'Opções:') -ForegroundColor White
    Write-Host -NoNewline '  -VencordDir PATH       ' -ForegroundColor Cyan
    Write-Host (T 'Directory where Vencord is cloned/updated (default: ~\Vencord)' 'Diretório onde o Vencord será clonado/atualizado (padrão: ~\Vencord)')
    Write-Host -NoNewline '  -Help, -h, --help      ' -ForegroundColor Cyan
    Write-Host (T 'Show this help message and exit' 'Exibe esta mensagem de ajuda e sai')
    Write-Host ''
    Write-Host (T 'Examples:' 'Exemplos:') -ForegroundColor White
    Write-Host "  irm $RepoUrl/releases/latest/download/install.ps1 | iex"
    Write-Host "  `$s = irm '$RepoUrl/releases/latest/download/install.ps1'; & ([scriptblock]::Create(`$s)) -VencordDir `"`$HOME\Vencord`""
    Write-Host ''
}

# Returns the pressed character, '' for Enter, or $null if no terminal is available
function Read-Key {
    try {
        while ($true) {
            $k = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
            if ($k.VirtualKeyCode -eq 13) { return '' }
            if ($k.Character -ne [char]0) { return [string]$k.Character }
        }
    } catch { return $null }
}

function Ask-YesNo([string]$En, [string]$Pt, [bool]$DefaultYes = $true) {
    if ($DefaultYes) { $hint = T 'Y/n' 'S/n' } else { $hint = T 'y/N' 's/N' }
    Write-Host -NoNewline '  '
    Write-Host -NoNewline '?' -ForegroundColor Yellow
    Write-Host -NoNewline " $(T $En $Pt) "
    Write-Host -NoNewline "[$hint]" -ForegroundColor DarkGray
    Write-Host -NoNewline ' '
    while ($true) {
        $k = Read-Key
        if ($null -eq $k) { Write-Host ''; return $DefaultYes }
        if ($k -eq '') { $ans = $DefaultYes }
        elseif ($k -match '^[YySs]$') { $ans = $true }
        elseif ($k -match '^[Nn]$') { $ans = $false }
        else { continue }
        if ($S.Interactive) { Clear-Line }
        elseif ($ans) { Write-Host (T 'yes' 'sim') }
        else { Write-Host (T 'no' 'não') }
        return $ans
    }
}

function ConvertTo-ArgString([string[]]$Items) {
    ($Items | ForEach-Object {
        if ($_ -eq '' -or $_ -match '[\s"]') {
            '"' + (($_ -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
        } else { $_ }
    }) -join ' '
}

# Runs a command hidden with a spinner on a single line (like spin_run in the bash script).
# Returns $true on success, $false on failure (after printing the tail of the log).
function Invoke-Spin {
    param(
        [string]$En, [string]$Pt,
        [string]$File, [string[]]$ArgList = @(),
        [string]$DoneEn = '', [string]$DonePt = '',
        [switch]$Clear,
        [string]$WorkDir = (Get-Location).ProviderPath
    )
    $msg  = T $En $Pt
    $done = if ($DoneEn) { T $DoneEn $DonePt } else { $msg }
    $frames = @('⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏')

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ($File -match '\.(cmd|bat)$') {
        $psi.FileName  = if ($env:ComSpec) { $env:ComSpec } else { 'cmd.exe' }
        $psi.Arguments = '/d /s /c "' + (ConvertTo-ArgString (@($File) + $ArgList)) + '"'
    } else {
        $psi.FileName  = $File
        $psi.Arguments = ConvertTo-ArgString $ArgList
    }
    $psi.WorkingDirectory       = $WorkDir
    $psi.UseShellExecute        = $false
    $psi.CreateNoWindow         = $true
    $psi.RedirectStandardInput  = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true

    $p = $null
    $log = ''
    $rc = 1
    try {
        if ($S.Interactive) { try { [Console]::CursorVisible = $false } catch {} }
        try {
            $p = [System.Diagnostics.Process]::Start($psi)
        } catch {
            $log = $_.Exception.Message
            $p = $null
        }
        if ($p) {
            $p.StandardInput.Close()
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            $i = 0
            while (-not $p.HasExited) {
                if ($S.Interactive) {
                    Write-Host -NoNewline "`r  "
                    Write-Host -NoNewline $frames[$i % $frames.Count] -ForegroundColor Cyan
                    Write-Host -NoNewline " $msg"
                }
                $i++
                Start-Sleep -Milliseconds 100
            }
            $p.WaitForExit()
            $rc  = $p.ExitCode
            $log = $outTask.Result + $errTask.Result
        }
    } finally {
        if ($p -and -not $p.HasExited) { try { $p.Kill() } catch {} }
        if ($S.Interactive) { try { [Console]::CursorVisible = $true } catch {} }
    }

    if ($rc -eq 0) {
        Clear-Line
        if (-not $Clear) { Write-Ok $done }
        return $true
    }
    Clear-Line
    Write-Line '✖' Red $msg "exit $rc"
    $lines = @($log -split "`r?`n" | Where-Object { $_ -ne '' } | Select-Object -Last 30)
    if ($lines.Count -gt 0) {
        Write-Host ("    ┌─ " + (T 'Command output (last lines):' 'Saída do comando (últimas linhas):')) -ForegroundColor DarkGray
        foreach ($l in $lines) {
            Write-Host -NoNewline '    │ ' -ForegroundColor DarkGray
            Write-Host $l
        }
        Write-Host '    └─' -ForegroundColor DarkGray
    }
    return $false
}

# ── Process, fetch, checksum & Git helpers ────────────────────────────────────
function Find-App([string]$Name) {
    $c = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    return $null
}

function Add-ToPath([string]$Dir) { $env:PATH = "$Dir;$env:PATH" }

function Invoke-Fetch([string]$Url, [string]$OutFile, [string]$En, [string]$Pt, [string]$DoneEn = '', [string]$DonePt = '', [switch]$Clear) {
    if ($S.Curl) { $exe = $S.Curl; $a = @('-fsSL', $Url, '-o', $OutFile) }
    else         { $exe = $S.Wget; $a = @('-qO', $OutFile, $Url) }
    $params = @{ En = $En; Pt = $Pt; File = $exe; ArgList = $a; DoneEn = $DoneEn; DonePt = $DonePt }
    if ($Clear) { $params.Clear = $true }
    return (Invoke-Spin @params)
}

function Test-FileSha256([string]$Path, [string]$Expected) {
    if (-not $Expected -or $Expected.StartsWith('__')) { return $true }
    try {
        $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $Expected.ToLowerInvariant()) {
            Write-Host "    │ expected: $($Expected.ToLowerInvariant())" -ForegroundColor DarkGray
            Write-Host "    │ got:      $actual" -ForegroundColor DarkGray
            return $false
        }
        return $true
    } catch {
        return $false
    }
}

# Git may be installed but missing from this session's PATH (e.g. just installed)
function Find-GitInKnownDirs {
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
        if (-not $base) { continue }
        $exe = Join-Path $base 'Git\cmd\git.exe'
        if (Test-Path -LiteralPath $exe) { return $exe }
    }
    return $null
}

# Picks up PATH entries added by installers after this session started
function Update-PathFromRegistry {
    $current = $env:PATH -split ';'
    $fresh = @([Environment]::GetEnvironmentVariable('Path', 'Machine'),
               [Environment]::GetEnvironmentVariable('Path', 'User')) |
        Where-Object { $_ } | ForEach-Object { $_ -split ';' } | Where-Object { $_ }
    foreach ($p in $fresh) { if ($current -notcontains $p) { $env:PATH += ";$p" } }
}

function Install-Git {
    $winget = Find-App 'winget.exe'
    if (-not $winget) {
        Stop-Install `
            (T 'Git is required, and winget is not available to install it automatically.' `
               'Git é necessário, mas o winget não está disponível para instalá-lo automaticamente.') `
            (T 'Download Git from https://git-scm.com/install/windows, install it, then run this installer again.' `
               'Baixe o Git em https://git-scm.com/install/windows, instale-o e execute este instalador novamente.')
    }
    if (-not (Ask-YesNo 'Install Git for Windows with winget (~350 MB installed)?' `
                        'Instalar o Git for Windows com winget (~350 MB instalado)?' $true)) {
        Stop-Cancelled (T 'Git installation cancelled.' 'Instalação do Git cancelada.')
    }
    $ok = Invoke-Spin -En 'Installing Git for Windows...' -Pt 'Instalando o Git for Windows...' -Clear `
        -File $winget -ArgList @('install', '--id', 'Git.Git', '--exact', '--source', 'winget', '--silent',
                                 '--accept-package-agreements', '--accept-source-agreements')
    if (-not $ok) {
        Stop-Install `
            (T 'Failed to install Git for Windows via winget.' 'Falha ao instalar o Git for Windows via winget.') `
            (T 'Install Git manually from https://git-scm.com/install/windows and run this installer again.' `
               'Instale o Git manualmente em https://git-scm.com/install/windows e execute este instalador novamente.')
    }

    Update-PathFromRegistry
    $git = Find-App 'git.exe'
    if (-not $git) { $git = Find-GitInKnownDirs }
    if (-not $git) {
        Stop-Install `
            (T 'Git finished installing, but git.exe could not be found in PATH.' `
               'A instalação do Git terminou, mas git.exe não foi encontrado no PATH.') `
            (T 'Open a new PowerShell window and run this installer again.' `
               'Abra uma nova janela do PowerShell e execute este instalador novamente.')
    }
    Add-ToPath (Split-Path -Parent $git)
    return $git
}

# ── Versions, Node.js & pnpm ──────────────────────────────────────────────────
# -1 (A<B), 0 (A=B), 1 (A>B); ignores pre-release suffixes
function Compare-Version([string]$A, [string]$B) {
    $l = @((($A -split '[-+]')[0]).Split('.'))
    $r = @((($B -split '[-+]')[0]).Split('.'))
    for ($i = 0; $i -lt 3; $i++) {
        $x = 0; $y = 0
        if ($i -lt $l.Count) { [void][int]::TryParse($l[$i], [ref]$x) }
        if ($i -lt $r.Count) { [void][int]::TryParse($r[$i], [ref]$y) }
        if ($x -lt $y) { return -1 }
        if ($x -gt $y) { return 1 }
    }
    return 0
}

function Get-NodePlatform {
    switch ($env:PROCESSOR_ARCHITECTURE) {
        'AMD64' { return 'win-x64' }
        'ARM64' { return 'win-arm64' }
        default { return $null }
    }
}

function Get-NodeVersion {
    $node = Find-App 'node'
    if (-not $node) { return '' }
    $ErrorActionPreference = 'Continue'
    $v = (& $node -v 2>$null | Select-Object -First 1)
    return ([string]$v).Trim() -replace '^v', ''
}

function Use-LocalNode {
    $platform = Get-NodePlatform
    if (-not $platform -or -not (Test-Path $InstallerDir)) { return }
    $bestHome = $null; $bestVersion = $null
    foreach ($dir in (Get-ChildItem -LiteralPath $InstallerDir -Directory -Filter "node-v*-$platform" -ErrorAction SilentlyContinue)) {
        if (-not (Test-Path (Join-Path $dir.FullName 'node.exe'))) { continue }
        $m = [regex]::Match($dir.Name, '^node-v(.+)-' + [regex]::Escape($platform) + '$')
        if (-not $m.Success) { continue }
        $v = $m.Groups[1].Value
        if ((Compare-Version $v $S.ReqNode) -ge 0 -and
            (-not $bestVersion -or (Compare-Version $v $bestVersion) -gt 0)) {
            $bestHome = $dir.FullName; $bestVersion = $v
        }
    }
    if ($bestHome) { Add-ToPath $bestHome }
}

function Get-LatestLtsNode([string]$Minimum) {
    try {
        $releases = Invoke-RestMethod -Uri 'https://nodejs.org/dist/index.json'
        foreach ($r in $releases) {
            if (-not $r.lts) { continue }
            $v = ([string]$r.version).TrimStart('v')
            if ((Compare-Version $v $Minimum) -ge 0) { return $v }
        }
    } catch {}
    return $null
}

function Install-Node {
    $ver = Get-LatestLtsNode $S.ReqNode
    if (-not $ver) {
        Stop-Install `
            (T "Could not find a Node.js LTS release matching version $($S.ReqNode)+." `
               "Não foi possível encontrar uma versão LTS do Node.js compatível com $($S.ReqNode)+.") `
            (T "Check your internet connection to nodejs.org, or install Node.js $($S.ReqNode)+ manually and retry." `
               "Verifique sua conexão com nodejs.org ou instale o Node.js $($S.ReqNode)+ manualmente e tente novamente.")
    }
    if (-not (Ask-YesNo "Download Node.js LTS $ver (~100 MB installed)?" "Baixar Node.js LTS $ver (~100 MB instalado)?" $true)) {
        Stop-Cancelled (T 'Node.js download cancelled.' 'Download do Node.js cancelado.')
    }
    $platform = Get-NodePlatform
    if (-not $platform) {
        Stop-Install `
            (T "Unsupported CPU architecture ($env:PROCESSOR_ARCHITECTURE) for automatic Node.js download." `
               "Arquitetura de CPU ($env:PROCESSOR_ARCHITECTURE) sem suporte para download automático do Node.js.") `
            (T "Install Node.js $($S.ReqNode)+ manually from https://nodejs.org and run this installer again." `
               "Instale o Node.js $($S.ReqNode)+ manualmente em https://nodejs.org e execute este instalador novamente.")
    }
    $archive   = Join-Path $InstallerDir "node-v$ver-$platform.zip"
    $extracted = Join-Path $InstallerDir "node-v$ver-$platform"
    New-Item -ItemType Directory -Force -Path $InstallerDir | Out-Null

    if (-not (Invoke-Fetch "https://nodejs.org/dist/v$ver/node-v$ver-$platform.zip" $archive `
            "Downloading Node.js LTS $ver..." "Baixando Node.js LTS $ver..." -Clear)) {
        Stop-Install `
            (T "Failed to download Node.js LTS $ver from nodejs.org." `
               "Falha ao baixar o Node.js LTS $ver de nodejs.org.") `
            (T "Check your internet connection or install Node.js $($S.ReqNode)+ manually from https://nodejs.org." `
               "Verifique sua conexão com a internet ou instale o Node.js $($S.ReqNode)+ manualmente em https://nodejs.org.")
    }

    $tar = Find-App 'tar.exe'
    if ($tar) {
        $ok = Invoke-Spin -En 'Extracting Node.js...' -Pt 'Extraindo Node.js...' -Clear `
            -File $tar -ArgList @('-xf', $archive, '-C', $InstallerDir)
    } else {
        $ps = Find-App 'powershell.exe'
        $cmd = "Expand-Archive -LiteralPath '$($archive -replace "'", "''")' -DestinationPath '$($InstallerDir -replace "'", "''")' -Force"
        $ok = Invoke-Spin -En 'Extracting Node.js...' -Pt 'Extraindo Node.js...' -Clear `
            -File $ps -ArgList @('-NoProfile', '-NonInteractive', '-Command', $cmd)
    }
    if (-not $ok) {
        Stop-Install `
            (T "Failed to extract the Node.js archive ($archive)." `
               "Falha ao extrair o arquivo do Node.js ($archive).") `
            (T "Make sure you have enough free disk space and write permissions in $InstallerDir." `
               "Verifique se há espaço livre em disco e permissão de escrita em $InstallerDir.")
    }
    Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue
    Add-ToPath $extracted
}

# Reads the version OUTSIDE the project so pnpm doesn't react to packageManager.
# Uses ProcessStartInfo so .cmd and .exe work reliably regardless of spaces or PS execution policy.
function Get-PnpmVersionOf([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return '' }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ($Path -match '\.(cmd|bat)$') {
        $psi.FileName  = if ($env:ComSpec) { $env:ComSpec } else { 'cmd.exe' }
        $psi.Arguments = '/d /s /c "' + (ConvertTo-ArgString @($Path, '-v')) + '"'
    } else {
        $psi.FileName  = $Path
        $psi.Arguments = '-v'
    }
    $psi.WorkingDirectory       = if ($env:TEMP) { $env:TEMP } else { $HOME }
    $psi.UseShellExecute        = $false
    $psi.CreateNoWindow         = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    # Prevent pnpm's self-management from delegating `-v` to a different version via an ancestor package.json.
    $psi.EnvironmentVariables['npm_config_manage_package_manager_versions'] = 'false'
    $p = $null
    try {
        $p = [System.Diagnostics.Process]::Start($psi)
        if (-not $p) { return '' }
        $out = $p.StandardOutput.ReadToEnd()
        [void]$p.WaitForExit(10000)
        $lines = @($out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+\.\d+\.\d+' })
        if ($lines.Count -gt 0) { return ($lines | Select-Object -Last 1) }
        return ''
    } catch {
        return ''
    } finally {
        if ($p -and -not $p.HasExited) { try { $p.Kill() } catch {} }
    }
}

# Collects all runnable Windows pnpm candidates (.exe or .cmd) — avoids extensionless Unix shims
function Get-PnpmCandidates {
    $seen = @{}
    $list = New-Object System.Collections.Generic.List[string]
    $add = {
        param([string]$p)
        if (-not $p -or -not (Test-Path -LiteralPath $p)) { return }
        $key = $p.ToLowerInvariant()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $list.Add($p)
        }
    }

    # 1. Local installer copies first (pnpm 12 native .exe, then npm .cmd shim)
    & $add $LocalPnpmExe
    & $add $LocalPnpmCmd

    # 2. All pnpm.exe / pnpm.cmd on PATH
    foreach ($name in @('pnpm.exe', 'pnpm.cmd')) {
        foreach ($cmd in (Get-Command $name -All -CommandType Application -ErrorAction SilentlyContinue)) {
            & $add $cmd.Source
        }
    }

    # 3. Common Windows pnpm install locations (even if not yet in this session's PATH)
    $knownDirs = @(
        $env:PNPM_HOME,
        (Join-Path $env:LOCALAPPDATA 'pnpm'),
        (Join-Path $env:APPDATA 'npm'),
        (Join-Path $HOME '.local\share\pnpm')
    ) | Where-Object { $_ }
    foreach ($dir in $knownDirs) {
        foreach ($name in @('pnpm.exe', 'pnpm.cmd')) {
            & $add (Join-Path $dir $name)
        }
    }

    return $list
}

function Use-LocalPnpm {
    $bestCmd = $null
    $bestVer = ''
    foreach ($candidate in (Get-PnpmCandidates)) {
        $v = Get-PnpmVersionOf $candidate
        if (-not $v) { continue }
        $meetsReq = (-not $S.ReqPnpm) -or ((Compare-Version $v $S.ReqPnpm) -ge 0)
        if ($meetsReq) {
            # Prefer the first matching candidate (local installer copy comes first)
            $S.PnpmCmd = $candidate
            Add-ToPath (Split-Path -Parent $candidate)
            return
        }
        if (-not $bestVer -or (Compare-Version $v $bestVer) -gt 0) {
            $bestCmd = $candidate
            $bestVer = $v
        }
    }
    $S.PnpmCmd = $bestCmd
    if ($bestCmd) { Add-ToPath (Split-Path -Parent $bestCmd) }
}

function Install-Pnpm {
    $ver  = if ($S.ReqPnpm) { $S.ReqPnpm } else { 'latest' }
    $spec = "pnpm@$ver"
    if (-not (Ask-YesNo "Download $spec with npm (about 10 MB installed)?" "Baixar $spec com npm (cerca de 10 MB instalado)?" $true)) {
        Stop-Cancelled (T 'pnpm download cancelled.' 'Download do pnpm cancelado.')
    }
    $npm = Find-App 'npm.cmd'
    if (-not $npm) {
        Stop-Install `
            (T 'npm.cmd was not found alongside Node.js.' 'npm.cmd não foi encontrado junto com o Node.js.') `
            (T 'Reinstall Node.js from https://nodejs.org and run this installer again.' `
               'Reinstale o Node.js em https://nodejs.org e execute este instalador novamente.')
    }
    # Clear any stale local pnpm installation so an older shim/binary cannot linger
    if (Test-Path -LiteralPath $PnpmHome) {
        Remove-Item -LiteralPath $PnpmHome -Recurse -Force -ErrorAction SilentlyContinue
    }
    New-Item -ItemType Directory -Force -Path $PnpmHome | Out-Null
    if (-not (Invoke-Spin -En "Installing $spec locally..." -Pt "Instalando $spec localmente..." -Clear `
            -File $npm -ArgList @('install', '--prefix', $PnpmHome, '--no-save', $spec) -WorkDir $InstallerDir)) {
        Stop-Install `
            (T "Failed to install $spec via npm." "Falha ao instalar $spec via npm.") `
            (T 'Check your internet connection to registry.npmjs.org and try again.' `
               'Verifique sua conexão com registry.npmjs.org e tente novamente.')
    }
    # Prefer pnpm 12's native pnpm.exe if present; otherwise fall back to npm's pnpm.cmd shim
    $S.PnpmCmd = if (Test-Path -LiteralPath $LocalPnpmExe) { $LocalPnpmExe } else { $LocalPnpmCmd }
    Add-ToPath (Split-Path -Parent $S.PnpmCmd)
}

function Report-Pnpm([string]$ViaEn = '', [string]$ViaPt = '') {
    $v = Get-PnpmVersionOf $S.PnpmCmd
    $notes = @(); $newer = $false
    if ($ViaEn) { $notes += (T "installed via $ViaEn" "instalado via $ViaPt") }
    if ($S.ReqPnpm -and $v -and (Compare-Version $v $S.ReqPnpm) -gt 0) {
        $newer = $true
        $notes += (T "newer than $($S.ReqPnpm)" "mais recente que $($S.ReqPnpm)")
    }
    $note = $notes -join ', '
    if ($newer) { Write-Warn "pnpm $v" $note } else { Write-Ok "pnpm $v" $note }
}

function Invoke-Pnpm([string]$En, [string]$Pt, [string]$DoneEn, [string]$DonePt, [string[]]$ArgList) {
    return (Invoke-Spin -En $En -Pt $Pt -DoneEn $DoneEn -DonePt $DonePt -File $S.PnpmCmd -ArgList $ArgList)
}

function Show-DocsLink {
    Write-Host ''
    Write-Info (T 'To install your custom build, follow this guide:' 'Para instalar sua build personalizada, siga este guia:')
    Write-Host ''
    Write-Host "    $DocsUrl" -ForegroundColor Blue
    Write-Host ("    " + (T "Built files: $VencordDir\dist" "Arquivos gerados: $VencordDir\dist")) -ForegroundColor DarkGray
}

# ══════════════════════════════════════════════════════════════════════════════
#  Main
# ══════════════════════════════════════════════════════════════════════════════
if ($Help) {
    Show-Help
    $global:LASTEXITCODE = 0
    return
}

$originalPath = $env:PATH
Push-Location
try {
    if ($S.Interactive) { try { Clear-Host } catch {} }
    Show-Banner

    # 1 ── Git & curl/wget ─────────────────────────────────────────────────────
    Write-Section '1/5' (T 'Checking requirements' 'Verificando requisitos')
    $gitNote = ''
    $git = Find-App 'git.exe'
    if (-not $git) {
        $known = Find-GitInKnownDirs
        if ($known) {
            $git = $known
            Add-ToPath (Split-Path -Parent $known)
        } else {
            $git = Install-Git
            $gitNote = T 'installed via winget' 'instalado via winget'
        }
    }
    $S.Curl = Find-App 'curl.exe'
    $S.Wget = if ($S.Curl) { $null } else { Find-App 'wget.exe' }
    if (-not $S.Curl -and -not $S.Wget) {
        Stop-Install `
            (T 'Neither curl.exe nor wget.exe was found in PATH.' 'Nem curl.exe nem wget.exe foram encontrados no PATH.') `
            (T 'Install curl (built into Windows 10/11) or wget, then run this installer again.' `
               'Instale o curl (nativo no Windows 10/11) ou wget e execute este instalador novamente.')
    }
    $ErrorActionPreference = 'Continue'
    $gitVer = ((& $git --version 2>$null | Select-Object -First 1) -replace '^git version\s+', '').Trim()
    if ($S.Curl) { $dlName = 'curl'; $dlVer = ((& $S.Curl --version 2>$null | Select-Object -First 1) -split '\s+')[1] }
    else         { $dlName = 'wget'; $dlVer = ((& $S.Wget --version 2>$null | Select-Object -First 1) -split '\s+')[2] }
    $ErrorActionPreference = 'Stop'
    Write-Host -NoNewline '  '
    Write-Host -NoNewline '✔' -ForegroundColor Green
    Write-Host -NoNewline " git $gitVer"
    if ($gitNote) { Write-Host -NoNewline " ($gitNote)" -ForegroundColor DarkGray }
    Write-Host -NoNewline ' '
    Write-Host -NoNewline '·' -ForegroundColor DarkGray
    Write-Host " $dlName $dlVer"

    # 2 ── Vencord repository ──────────────────────────────────────────────────
    $vencordShow = $VencordDir
    $homePrefix = $HOME.TrimEnd('\') + '\'
    if ($VencordDir.StartsWith($homePrefix, [StringComparison]::OrdinalIgnoreCase)) {
        $vencordShow = '~\' + $VencordDir.Substring($homePrefix.Length)
    }
    Write-Section '2/5' (T 'Vencord repository' 'Repositório do Vencord') $vencordShow
    if (Test-Path -LiteralPath (Join-Path $VencordDir '.git') -PathType Container) {
        if (Ask-YesNo "Vencord found at $vencordShow. Update it?" "Vencord encontrado em $vencordShow. Atualizar?" $true) {
            if (-not (Invoke-Spin -En 'Updating Vencord...' -Pt 'Atualizando o Vencord...' -Clear `
                    -File $git -ArgList @('-C', $VencordDir, 'pull', '--ff-only'))) {
                Stop-Install `
                    (T "Could not update Vencord at $vencordShow (git pull --ff-only)." `
                       "Não foi possível atualizar o Vencord em $vencordShow (git pull --ff-only).") `
                    (T "Check your internet connection to github.com, or check for local changes / diverged commits in $vencordShow (you can also clean/remove it or pass -VencordDir)." `
                       "Verifique sua conexão com github.com ou se há alterações locais / commits divergentes em $vencordShow (você também pode limpar/remover a pasta ou usar -VencordDir).")
            }
            Write-Ok (T "Vencord at $vencordShow" "Vencord em $vencordShow") (T 'updated' 'atualizado')
        } else {
            Write-Ok (T "Vencord at $vencordShow" "Vencord em $vencordShow") (T 'not updated' 'não atualizado')
        }
    } elseif (Test-Path -LiteralPath $VencordDir) {
        Stop-Install `
            (T "$vencordShow already exists, but it is not a Git repository." `
               "$vencordShow já existe, mas não é um repositório Git.") `
            (T "Move or delete $vencordShow, or re-run with -VencordDir <other-path>." `
               "Mova ou apague $vencordShow, ou execute novamente com -VencordDir <outro-caminho>.")
    } else {
        if (-not (Invoke-Spin -En 'Cloning Vencord...' -Pt 'Clonando o Vencord...' `
                -DoneEn "Vencord cloned to $vencordShow" -DonePt "Vencord clonado em $vencordShow" `
                -File $git -ArgList @('clone', $VencordRepo, $VencordDir))) {
            Stop-Install `
                (T "Failed to clone Vencord from $VencordRepo." "Falha ao clonar o Vencord de $VencordRepo.") `
                (T 'Check your internet connection and verify that Git can access github.com.' `
                   'Verifique sua conexão com a internet e se o Git consegue acessar github.com.')
        }
    }
    try { Set-Location -LiteralPath $VencordDir }
    catch {
        Stop-Install `
            (T "Cannot access directory $vencordShow." "Não foi possível acessar o diretório $vencordShow.") `
            (T 'Check folder permissions and try again.' 'Verifique as permissões da pasta e tente novamente.')
    }

    # 3 ── Node & pnpm (versions from package.json) ────────────────────────────
    if (-not (Test-Path 'package.json')) {
        Stop-Install `
            (T "package.json was not found inside $vencordShow." "package.json não foi encontrado em $vencordShow.") `
            (T 'The Vencord folder looks incomplete or corrupted. Delete it and run this installer again.' `
               'A pasta do Vencord parece incompleta ou corrompida. Apague-a e execute este instalador novamente.')
    }
    $package = Get-Content 'package.json' -Raw | ConvertFrom-Json
    $m = [regex]::Match([string]$package.engines.node, '\d+')
    if ($m.Success) { $S.ReqNode = $m.Value }
    $m = [regex]::Match([string]$package.packageManager, 'pnpm@([^+]+)')
    if ($m.Success) { $S.ReqPnpm = $m.Groups[1].Value }

    $pnpmReqShown = if ($S.ReqPnpm) { $S.ReqPnpm } else { 'latest' }
    Write-Section '3/5' (T 'Node.js & pnpm' 'Node.js e pnpm') "Node ≥ $($S.ReqNode) · pnpm $pnpmReqShown"

    # Node
    Use-LocalNode
    $curNode = Get-NodeVersion
    if ($curNode -and (Compare-Version $curNode $S.ReqNode) -ge 0) {
        Write-Ok "Node.js v$curNode"
    } else {
        Install-Node
        $curNode = Get-NodeVersion
        if (-not $curNode -or (Compare-Version $curNode $S.ReqNode) -lt 0) {
            Stop-Install `
                (T "Node.js $($S.ReqNode)+ is still not available after installation." `
                   "Node.js $($S.ReqNode)+ ainda não está disponível após a instalação.") `
                (T 'Open a new PowerShell window and run this installer again.' `
                   'Abra uma nova janela do PowerShell e execute este instalador novamente.')
        }
        Write-Ok "Node.js v$curNode" (T 'installed via local download' 'instalado via download local')
    }

    # pnpm (a newer version is fine; an older one or none triggers the installer prompt)
    Use-LocalPnpm
    $pnpmVer = Get-PnpmVersionOf $S.PnpmCmd
    if ($pnpmVer -and (-not $S.ReqPnpm -or (Compare-Version $pnpmVer $S.ReqPnpm) -ge 0)) {
        Report-Pnpm
    } else {
        Install-Pnpm
        if (-not (Get-PnpmVersionOf $S.PnpmCmd)) {
            Stop-Install `
                (T 'pnpm was not found after installation.' 'pnpm não foi encontrado após a instalação.') `
                (T 'Open a new PowerShell window and run this installer again.' `
                   'Abra uma nova janela do PowerShell e execute este instalador novamente.')
        }
        Report-Pnpm 'local npm install' 'npm local'
    }

    # 4 ── Dependencies + plugin ───────────────────────────────────────────────
    Write-Section '4/5' (T 'Setting up' 'Configurando')
    if (-not (Invoke-Pnpm 'Installing Vencord dependencies...' 'Instalando dependências do Vencord...' 'Dependencies installed' 'Dependências instaladas' @('install', '--frozen-lockfile'))) {
        Stop-Install `
            (T "Failed to install Vencord's npm dependencies (pnpm install --frozen-lockfile)." `
               "Falha ao instalar as dependências do Vencord (pnpm install --frozen-lockfile).") `
            (T "Check your internet connection and the output above. If Vencord's lockfile changed, try updating Vencord first." `
               "Verifique sua conexão com a internet e a saída acima. Se o lockfile do Vencord mudou, tente atualizar o Vencord primeiro.")
    }

    $pluginDir  = Join-Path (Join-Path (Join-Path $VencordDir 'src') 'userplugins') $PluginName
    $pluginFile = Join-Path $pluginDir 'index.ts'
    $pluginOk   = $false
    try { New-Item -ItemType Directory -Force -Path $pluginDir | Out-Null; $pluginOk = $true } catch {}
    if ($pluginOk) {
        $pluginOk = Invoke-Fetch $PluginUrl $pluginFile `
            'Downloading VideoGuardBypasser plugin...' 'Baixando o plugin VideoGuardBypasser...' `
            'VideoGuardBypasser plugin installed' 'Plugin VideoGuardBypasser instalado'
    }
    if (-not $pluginOk) {
        Stop-Install `
            (T "Failed to download the VideoGuardBypasser plugin from $PluginUrl." `
               "Falha ao baixar o plugin VideoGuardBypasser de $PluginUrl.") `
            (T 'Check your internet connection to GitHub Releases and try again.' `
               'Verifique sua conexão com o GitHub Releases e tente novamente.')
    }
    if (-not (Test-FileSha256 $pluginFile $PluginSha256)) {
        Remove-Item -LiteralPath $pluginFile -Force -ErrorAction SilentlyContinue
        Stop-Install `
            (T 'SHA-256 checksum mismatch for the downloaded VideoGuardBypasser plugin.' `
               'O hash SHA-256 do plugin VideoGuardBypasser baixado não confere.') `
            (T "The file was removed for safety. Re-run the latest installer from $RepoUrl/releases/latest." `
               "O arquivo foi removido por segurança. Execute novamente o instalador mais recente em $RepoUrl/releases/latest.")
    }

    # 5 ── Instalação no Discord Desktop ───────────────────────────────────────
    Write-Section '5/5' 'Instalação no Discord Desktop'
    Write-Info 'O instalador será configurado exclusivamente para o aplicativo Discord.'

            if (-not (Invoke-Pnpm 'Building Vencord...' 'Compilando o Vencord...' 'Vencord built' 'Vencord compilado' @('build'))) {
                Stop-Install `
                    (T 'Vencord build failed (pnpm build).' 'Falha ao compilar o Vencord (pnpm build).') `
                    (T 'Review the compiler output above. If VideoGuardBypasser failed to compile against a new Vencord update, please report it.' `
                       'Verifique a saída do compilador acima. Se o VideoGuardBypasser falhou após uma atualização do Vencord, reporte o erro.')
            }
            $injectorDir = Join-Path (Join-Path $VencordDir 'dist') 'Installer'
            $injectorBin = Join-Path $injectorDir 'VencordInstallerCli.exe'
            New-Item -ItemType Directory -Force -Path $injectorDir | Out-Null
            if (-not (Invoke-Fetch "$VencordInstallerBase/VencordInstallerCli.exe" $injectorBin `
                    'Downloading Vencord injector...' 'Baixando o injetor do Vencord...' `
                    'Vencord injector ready' 'Injetor do Vencord pronto')) {
                Stop-Install `
                    (T 'Failed to download the Vencord injector (VencordInstallerCli.exe).' `
                       'Falha ao baixar o injetor do Vencord (VencordInstallerCli.exe).') `
                    (T "Check your internet connection or run 'pnpm inject' manually inside $vencordShow." `
                       "Verifique sua conexão com a internet ou execute 'pnpm inject' manualmente dentro de $vencordShow.")
            }
            Write-Info (T 'Select your Discord installation below:' 'Selecione sua instalação do Discord abaixo:')
            Write-Host ''
            $prevDataDir = $env:VENCORD_USER_DATA_DIR
            $prevDevInst = $env:VENCORD_DEV_INSTALL
            $ErrorActionPreference = 'Continue'
            try {
                $env:VENCORD_USER_DATA_DIR = $VencordDir
                $env:VENCORD_DEV_INSTALL   = '1'
                & $injectorBin --install
                $injectRc = $LASTEXITCODE
            } finally {
                $env:VENCORD_USER_DATA_DIR = $prevDataDir
                $env:VENCORD_DEV_INSTALL   = $prevDevInst
                $ErrorActionPreference = 'Stop'
            }
            if ($injectRc -ne 0) {
                Stop-Install `
                    (T "Vencord injection failed (exit $injectRc)." "Falha ao injetar o Vencord no Discord (código $injectRc).") `
                    (T "Make sure Discord Desktop is installed and fully closed, then re-run 'pnpm inject' inside $vencordShow." `
                       "Verifique se o Discord Desktop está instalado e fechado, e execute novamente 'pnpm inject' dentro de $vencordShow.")
            }
            Write-Host ''
            $final = T 'Restart Discord to load VideoGuardBypasser.' `
                       'Reinicie o Discord para carregar o VideoGuardBypasser.'
        


    # 6 ── Done ────────────────────────────────────────────────────────────────
    $doneMsg = '✦ ' + (T 'All done! Installation complete.' 'Tudo pronto! Instalação concluída.')
    Write-Host ''
    Write-Host "  $doneMsg" -ForegroundColor Green
    Write-Host "    $RepoUrl" -ForegroundColor DarkGray
    Write-Host ''
    Write-Info $final
    Write-Host ''
    $S.Finished = $true
    $global:LASTEXITCODE = 0
}
catch {
    if ($_.Exception.Message -ne 'VG_ABORT') {
        Write-Fail (T "Unexpected installer error: $($_.Exception.Message)" "Erro inesperado no instalador: $($_.Exception.Message)")
        Write-Host ("    " + (T 'Need help?' 'Precisa de ajuda?') + " $IssuesUrl") -ForegroundColor DarkGray
        Write-Host ''
        $global:LASTEXITCODE = 1
        $S.Finished = $true
    }
}
finally {
    if ($S.Interactive) { try { [Console]::CursorVisible = $true } catch {} }
    if (-not $S.Finished) {   # Ctrl+C
        Write-Host ''
        Write-Fail (T 'Installation cancelled by user.' 'Instalação cancelada pelo usuário.')
        $global:LASTEXITCODE = 130
    }
    $env:PATH = $originalPath
    Pop-Location
}
