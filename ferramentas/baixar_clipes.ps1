<#
.SYNOPSIS
    Script 2 - Downloader de clipes do TikTok por projeto.

.DESCRIPTION
    Permite baixar videos do TikTok como clipes dentro da pasta CLIPES/
    de um projeto existente (criado pelo pipeline_projeto.ps1).

    Fluxo:
      1. Lista projetos existentes em PROJETOS/
      2. Usuario seleciona um projeto pelo numero
      3. Loop: pedir link -> baixar para CLIPES/ -> repetir
      4. Digitar 0 volta a selecao de projetos

.NOTES
    Autor : Diego (gerado por IA)
    Data  : 2026-08-10

    Execucao:
      powershell.exe -ExecutionPolicy Bypass -File "%~dp0baixar_clipes.ps1"
#>

# ============================================================================
# CONFIGURACAO
# ============================================================================

# Pasta base dos projetos
$ProjetosBase = Join-Path ([Environment]::GetFolderPath('Desktop')) "PROJETO\Projetos"

# Caminho do modulo compartilhado (mesmo diretorio deste script)
$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Definition
$ModulePath = Join-Path $ScriptDir "TikTokDownloader.psm1"

# ============================================================================
# IMPORTAR MODULO COMPARTILHADO
# ============================================================================

if (-not (Test-Path $ModulePath)) {
    Write-Host "`n[ERRO FATAL] Modulo TikTokDownloader.psm1 nao encontrado em:" -ForegroundColor Red
    Write-Host "  $ModulePath" -ForegroundColor Red
    Write-Host "Certifique-se de que o arquivo esta na mesma pasta deste script." -ForegroundColor Yellow
    exit 1
}

Import-Module $ModulePath -Force -ErrorAction Stop

# ============================================================================
# FUNCOES
# ============================================================================

function Select-Project {
    <#
    .SYNOPSIS
        Lista os projetos existentes e permite ao usuario selecionar um pelo numero.

    .OUTPUTS
        [string] Caminho completo da pasta do projeto selecionado, ou $null se cancelado.
    #>

    # Listar subpastas em PROJETOS/ (cada subpasta = um projeto)
    $projetos = Get-ChildItem -Path $ProjetosBase -Directory | Sort-Object Name

    if ($projetos.Count -eq 0) {
        Write-Host "`n  [AVISO] Nenhum projeto encontrado em:" -ForegroundColor Yellow
        Write-Host "  $ProjetosBase" -ForegroundColor Yellow
        Write-Host "  Execute primeiro o pipeline_projeto.ps1 para criar um projeto." -ForegroundColor DarkGray
        return $null
    }

    Write-Host ""
    Write-Host "  +---------------------------------------------------------+" -ForegroundColor Cyan
    Write-Host "  |  PROJETOS DISPONIVEIS                                   |" -ForegroundColor Cyan
    Write-Host "  +---------------------------------------------------------+" -ForegroundColor Cyan
    Write-Host ""

    for ($i = 0; $i -lt $projetos.Count; $i++) {
        $numero   = $i + 1
        $nome     = $projetos[$i].Name
        # Contar quantos clipes ja existem na pasta CLIPES/
        $clipesDir = Join-Path $projetos[$i].FullName "CLIPES"
        $qtdClipes = 0
        if (Test-Path $clipesDir) {
            $qtdClipes = (Get-ChildItem -Path $clipesDir -File -ErrorAction SilentlyContinue).Count
        }

        if ($qtdClipes -gt 0) {
            $indicador = "($qtdClipes clipes)"
        } else {
            $indicador = "(vazio)"
        }
        Write-Host "    [$numero] $nome  " -ForegroundColor White -NoNewline
        Write-Host "$indicador" -ForegroundColor DarkGray
    }

    Write-Host ""
    $escolha = Read-Host "  Selecione o numero do projeto (ou 'sair' para encerrar)"

    # Verificar se o usuario quer sair
    if ($escolha -eq "sair" -or $escolha -eq "exit" -or $escolha -eq "q") {
        return $null
    }

    # Validar entrada numerica
    $numero = 0
    if (-not [int]::TryParse($escolha, [ref]$numero)) {
        Write-Host "  [ERRO] Entrada invalida. Digite um numero." -ForegroundColor Red
        return Select-Project   # Recursao - pedir novamente
    }

    if ($numero -lt 1 -or $numero -gt $projetos.Count) {
        Write-Host "  [ERRO] Numero fora do intervalo. Escolha entre 1 e $($projetos.Count)." -ForegroundColor Red
        return Select-Project   # Recursao - pedir novamente
    }

    $projetoSelecionado = $projetos[$numero - 1]
    return $projetoSelecionado.FullName
}

function Get-NextClipName {
    <#
    .SYNOPSIS
        Gera o proximo nome de arquivo para um clipe na pasta CLIPES/.
        Formato: clipe_001.mp4, clipe_002.mp4, etc.

    .PARAMETER ClipesDir
        Caminho da pasta CLIPES/ do projeto.

    .OUTPUTS
        [string] Nome do proximo arquivo (ex.: clipe_003.mp4).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ClipesDir
    )

    $existentes = Get-ChildItem -Path $ClipesDir -Filter "clipe_*.mp4" -File -ErrorAction SilentlyContinue
    $proximoNum = $existentes.Count + 1
    return "clipe_{0:D3}.mp4" -f $proximoNum
}

function Start-ClipDownloadLoop {
    <#
    .SYNOPSIS
        Loop principal de download de clipes para um projeto selecionado.

    .PARAMETER ProjectPath
        Caminho completo da pasta raiz do projeto.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProjectPath
    )

    $nomeProjeto = Split-Path $ProjectPath -Leaf
    $clipesDir   = Join-Path $ProjectPath "CLIPES"

    # Garantir que a pasta CLIPES existe (seguranca)
    if (-not (Test-Path $clipesDir)) {
        New-Item -ItemType Directory -Path $clipesDir -Force | Out-Null
        Write-Host "  Pasta CLIPES/ criada automaticamente." -ForegroundColor DarkGray
    }

    # Limitar tamanho do nome para o box
    $nomeDisplay = $nomeProjeto
    if ($nomeDisplay.Length -gt 44) {
        $nomeDisplay = $nomeDisplay.Substring(0, 41) + "..."
    }
    $nomeDisplay = $nomeDisplay.PadRight(44)

    Write-Host ""
    Write-Host "  +---------------------------------------------------------+" -ForegroundColor Green
    Write-Host "  |  PROJETO: $nomeDisplay|" -ForegroundColor Green
    Write-Host "  +---------------------------------------------------------+" -ForegroundColor Green
    Write-Host "  Destino: $clipesDir" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "  Digite o link do TikTok para baixar como clipe." -ForegroundColor White
    Write-Host "  Digite 0 para voltar a selecao de projetos." -ForegroundColor DarkGray
    Write-Host ""

    # Contador de clipes baixados nesta sessao
    $clipesBaixados = 0

    while ($true) {
        $link = Read-Host "  Link do TikTok (ou 0 para voltar)"

        # Verificar se o usuario quer voltar a selecao de projetos
        if ($link -eq "0") {
            Write-Host ""
            if ($clipesBaixados -gt 0) {
                Write-Host "  -- Sessao encerrada --" -ForegroundColor Cyan
                Write-Host "  Clipes baixados nesta sessao: $clipesBaixados" -ForegroundColor Green
                Write-Host "  Pasta: $clipesDir" -ForegroundColor DarkGray
            }
            Write-Host ""
            return   # Volta ao loop principal (selecao de projetos)
        }

        # Ignorar entradas vazias
        if ([string]::IsNullOrWhiteSpace($link)) {
            Write-Host "  [AVISO] Nenhum link informado. Tente novamente." -ForegroundColor Yellow
            continue
        }

        # Gerar nome do proximo clipe
        $nomeClipe    = Get-NextClipName -ClipesDir $clipesDir
        $caminhoClipe = Join-Path $clipesDir $nomeClipe

        Write-Host ""
        Write-Host "  Baixando $nomeClipe..." -ForegroundColor Yellow

        $resultado = Download-TikTokVideo -Url $link -OutputPath $caminhoClipe

        if ($resultado) {
            $clipesBaixados++
            Write-Host "  [OK] $nomeClipe salvo com sucesso!" -ForegroundColor Green
            Write-Host "  Total na sessao: $clipesBaixados clipe(s)" -ForegroundColor DarkGray
        }
        else {
            Write-Host "  [FALHA] Nao foi possivel baixar o clipe. Tente outro link." -ForegroundColor Red
        }

        Write-Host ""
    }
}

# ============================================================================
# FLUXO PRINCIPAL
# ============================================================================

function Start-ClipDownloader {
    <#
    .SYNOPSIS
        Ponto de entrada - loop principal do downloader de clipes.
    #>

    Clear-Host
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "  DOWNLOADER DE CLIPES - TIKTOK" -ForegroundColor Cyan
    Write-Host "  $(Get-Date -Format 'dd/MM/yyyy HH:mm')" -ForegroundColor DarkGray
    Write-Host "============================================================" -ForegroundColor Cyan

    # Verificar se a pasta base existe
    if (-not (Test-Path $ProjetosBase)) {
        Write-Host "`n  [ERRO FATAL] Pasta de projetos nao encontrada:" -ForegroundColor Red
        Write-Host "  $ProjetosBase" -ForegroundColor Red
        return
    }

    # Loop principal: selecionar projeto -> baixar clipes -> voltar
    while ($true) {
        $projetoSelecionado = Select-Project

        if (-not $projetoSelecionado) {
            # Usuario digitou sair ou nao ha projetos
            Write-Host ""
            Write-Host "  Encerrando o downloader de clipes." -ForegroundColor DarkGray
            Write-Host ""
            return
        }

        # Iniciar loop de download de clipes para o projeto selecionado
        Start-ClipDownloadLoop -ProjectPath $projetoSelecionado

        # Ao retornar (usuario digitou 0), volta para a selecao de projetos
    }
}

# ============================================================================
# PONTO DE ENTRADA
# ============================================================================
Start-ClipDownloader
