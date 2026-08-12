<#
.SYNOPSIS
    Modulo compartilhado para download de videos do TikTok via TikWM API.

.DESCRIPTION
    Exporta a funcao Download-TikTokVideo, utilizada por:
      - pipeline_projeto.ps1  (Script 1)
      - baixar_clipes.ps1     (Script 2)

    Usa a API publica TikWM (https://www.tikwm.com/api/) para obter
    o link direto do video sem marca d'agua. Nao requer chave de API.

.NOTES
    Autor : Diego (gerado por IA)
    Data  : 2026-08-10
#>

# ============================================================================
# CONFIGURACAO DA API DE DOWNLOAD DO TIKTOK (TikWM)
# Se precisar trocar de provedor no futuro, altere apenas estas variaveis
# e a logica de parsing na secao 5 da funcao Download-TikTokVideo.
# ============================================================================

# URL do endpoint da TikWM API
$script:TikTokApiUrl = "https://www.tikwm.com/api/"

# Headers HTTP (TikWM nao exige chave de autenticacao)
$script:TikTokApiHeaders = @{
    "Content-Type" = "application/x-www-form-urlencoded"
    "User-Agent"   = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"
    "Accept"       = "application/json"
}

# Timeout em segundos para a requisicao HTTP
$script:TikTokApiTimeoutSec = 120

# Preferir HD quando disponivel? ($true = tenta hdplay primeiro, $false = usa play padrao)
$script:PreferHD = $true

# ============================================================================
# FUNCOES EXPORTADAS
# ============================================================================

function Download-TikTokVideo {
    <#
    .SYNOPSIS
        Baixa um video do TikTok sem marca d'agua usando a API TikWM.

    .PARAMETER Url
        Link completo do TikTok (ex.: https://www.tiktok.com/@user/video/1234567890).

    .PARAMETER OutputPath
        Caminho completo do arquivo de saida (ex.: C:\...\VIDEO\video.mp4).

    .OUTPUTS
        [string] Caminho do arquivo salvo, ou $null em caso de erro.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Url,

        [Parameter(Mandatory)]
        [string]$OutputPath
    )

    # ---------------------------------------------------------------
    # 1. Validar URL basica
    # ---------------------------------------------------------------
    if ($Url -notmatch "tiktok\.com|vm\.tiktok") {
        Write-Host "  [ERRO] O link informado nao parece ser do TikTok: $Url" -ForegroundColor Red
        return $null
    }

    # ---------------------------------------------------------------
    # 2. Garantir que a pasta de destino existe
    # ---------------------------------------------------------------
    $outDir = Split-Path -Path $OutputPath -Parent
    if (-not (Test-Path $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }

    # ---------------------------------------------------------------
    # 3. Chamar a API TikWM
    #    Envia POST com o campo "url" no body (form-urlencoded)
    # ---------------------------------------------------------------
    Write-Host "  Consultando TikWM API..." -ForegroundColor DarkGray

    $body = "url=$([System.Uri]::EscapeDataString($Url))&count=12&cursor=0&web=1&hd=1"

    try {
        $response = Invoke-RestMethod `
            -Uri     $script:TikTokApiUrl `
            -Method  Post `
            -Headers $script:TikTokApiHeaders `
            -Body    $body `
            -TimeoutSec $script:TikTokApiTimeoutSec `
            -ErrorAction Stop
    }
    catch {
        Write-Host "  [ERRO] Falha ao chamar a API TikWM." -ForegroundColor Red
        Write-Host "  Detalhes: $($_.Exception.Message)" -ForegroundColor DarkRed
        return $null
    }

    # ---------------------------------------------------------------
    # 4. Verificar se a API retornou sucesso
    # ---------------------------------------------------------------
    if (-not $response) {
        Write-Host "  [ERRO] Resposta vazia da API TikWM." -ForegroundColor Red
        return $null
    }

    if ($response.code -ne 0) {
        $msg = if ($response.msg) { $response.msg } else { "Codigo: $($response.code)" }
        Write-Host "  [ERRO] TikWM retornou erro: $msg" -ForegroundColor Red
        return $null
    }

    if (-not $response.data) {
        Write-Host "  [ERRO] Resposta da API nao contem campo 'data'." -ForegroundColor Red
        return $null
    }

    # ---------------------------------------------------------------
    # 5. Extrair a URL direta do video (sem marca d'agua)
    #    TikWM retorna:
    #      data.play    -> video sem watermark (qualidade padrao)
    #      data.hdplay  -> video sem watermark (HD, quando disponivel)
    #      data.wmplay  -> video COM watermark
    #      data.music   -> audio da musica
    # ---------------------------------------------------------------
    $downloadUrl = $null

    if ($script:PreferHD -and $response.data.hdplay) {
        $downloadUrl = $response.data.hdplay
        Write-Host "  Qualidade: HD" -ForegroundColor DarkGray
    }
    elseif ($response.data.play) {
        $downloadUrl = $response.data.play
        Write-Host "  Qualidade: Padrao" -ForegroundColor DarkGray
    }
    else {
        Write-Host "  [ERRO] Nao foi possivel extrair URL de download da resposta." -ForegroundColor Red
        Write-Host "  Resposta recebida:" -ForegroundColor DarkRed
        try {
            $jsonStr = $response | ConvertTo-Json -Depth 5
            Write-Host "  $jsonStr" -ForegroundColor DarkRed
        } catch {
            Write-Host "  (nao foi possivel serializar a resposta)" -ForegroundColor DarkRed
        }
        return $null
    }

    # Exibir info do video se disponivel
    if ($downloadUrl -match "^/") {
        $downloadUrl = "https://www.tikwm.com$downloadUrl"
    }

    if ($response.data.title) {
        $titulo = $response.data.title
        if ($titulo.Length -gt 80) { $titulo = $titulo.Substring(0, 77) + "..." }
        Write-Host "  Titulo: $titulo" -ForegroundColor DarkGray
    }
    if ($response.data.author -and $response.data.author.unique_id) {
        Write-Host "  Autor: @$($response.data.author.unique_id)" -ForegroundColor DarkGray
    }

    # ---------------------------------------------------------------
    # 6. Baixar o arquivo de video da URL obtida
    # ---------------------------------------------------------------
    Write-Host "  Baixando arquivo de video..." -ForegroundColor DarkGray

    try {
        # Usar WebClient para melhor performance em arquivos grandes
        $webClient = New-Object System.Net.WebClient
        $webClient.Headers.Add("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64)")
        $webClient.Headers.Add("Referer", "https://www.tikwm.com/")
        $webClient.DownloadFile($downloadUrl, $OutputPath)
        $webClient.Dispose()
    }
    catch {
        Write-Host "  [ERRO] Falha ao baixar o arquivo de video." -ForegroundColor Red
        Write-Host "  URL: $downloadUrl" -ForegroundColor DarkRed
        Write-Host "  Detalhes: $($_.Exception.Message)" -ForegroundColor DarkRed
        return $null
    }

    # ---------------------------------------------------------------
    # 7. Validar se o arquivo foi salvo corretamente
    # ---------------------------------------------------------------
    if (-not (Test-Path $OutputPath)) {
        Write-Host "  [ERRO] O arquivo nao foi encontrado apos o download." -ForegroundColor Red
        return $null
    }

    $fileSize = (Get-Item $OutputPath).Length
    if ($fileSize -lt 10000) {
        # Arquivo muito pequeno - provavelmente nao e um video valido
        $fileSizeKB = [math]::Round($fileSize / 1024, 1)
        Write-Host "  [AVISO] O arquivo baixado tem apenas $fileSizeKB KB. Pode nao ser um video valido." -ForegroundColor Yellow
    }

    $fileSizeMB = [math]::Round($fileSize / 1048576, 2)
    Write-Host "  Arquivo salvo com sucesso ($fileSizeMB MB)" -ForegroundColor Green

    return $OutputPath
}

# ============================================================================
# EXPORTAR FUNCOES DO MODULO
# ============================================================================
Export-ModuleMember -Function Download-TikTokVideo
