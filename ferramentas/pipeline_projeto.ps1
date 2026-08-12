<#
.SYNOPSIS
    Script 1 - Pipeline completo de projeto TikTok.

.DESCRIPTION
    Automatiza o fluxo de producao de conteudo:
      1. Pergunta link do TikTok + nome do projeto
      2. Cria estrutura de pastas
      3. Baixa o video (API dedicada via modulo TikTokDownloader)
      4. Transcreve o audio (AssemblyAI)
      5. Gera narracao (ElevenLabs TTS)
      6. Remove silencios (FFmpeg silenceremove)

.NOTES
    Autor : Diego (gerado por IA)
    Data  : 2026-08-10

    Execucao:
      powershell.exe -ExecutionPolicy Bypass -File "%~dp0pipeline_projeto.ps1"
#>

# ============================================================================
# CONFIGURACAO - CHAVES DE API
# Altere aqui se as chaves mudarem.
# Alternativa: mover para um arquivo .env ou config.psd1 e ler com Get-Content.
# ============================================================================

# Ler chaves do arquivo .env na raiz do PROJETO
$EnvFile = Join-Path (Split-Path $PSScriptRoot -Parent) ".env"

if (-not (Test-Path $EnvFile)) {
    Write-Host "[ERRO FATAL] Arquivo .env nao encontrado em: $EnvFile" -ForegroundColor Red
    Write-Host "  Copie o arquivo .env.example para .env e preencha suas chaves de API." -ForegroundColor Yellow
    exit 1
}

# Parser simples de .env (ignora linhas vazias e comentarios)
$envVars = @{}
Get-Content $EnvFile | ForEach-Object {
    $line = $_.Trim()
    if ($line -and -not $line.StartsWith("#")) {
        $parts = $line -split "=", 2
        if ($parts.Count -eq 2) {
            $envVars[$parts[0].Trim()] = $parts[1].Trim()
        }
    }
}

$AssemblyAI_ApiKey   = $envVars["ASSEMBLYAI_API_KEY"]
$ElevenLabs_ApiKey   = $envVars["ELEVENLABS_API_KEY"]
$ElevenLabs_VoiceId  = $envVars["ELEVENLABS_VOICE_ID"]

# Validar que as chaves foram carregadas
if (-not $AssemblyAI_ApiKey -or -not $ElevenLabs_ApiKey -or -not $ElevenLabs_VoiceId) {
    Write-Host "[ERRO FATAL] Chaves de API incompletas no arquivo .env" -ForegroundColor Red
    Write-Host "  Verifique se ASSEMBLYAI_API_KEY, ELEVENLABS_API_KEY e ELEVENLABS_VOICE_ID estao definidos." -ForegroundColor Yellow
    exit 1
}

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
# VERIFICAR DEPENDENCIAS
# ============================================================================

function Test-Prerequisites {
    <#
    .SYNOPSIS
        Verifica se o ffmpeg esta disponivel no PATH.
        Atualiza o PATH a partir do registro antes de verificar,
        para encontrar ferramentas recem-instaladas (ex.: via winget).
    #>

    # Atualizar PATH com os valores mais recentes do registro (Machine + User)
    $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath    = [System.Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path    = "$machinePath;$userPath"

    $ffmpeg = Get-Command ffmpeg -ErrorAction SilentlyContinue
    if (-not $ffmpeg) {
        Write-Host "`n[ERRO FATAL] FFmpeg nao encontrado no PATH do sistema." -ForegroundColor Red
        Write-Host "  Instale o FFmpeg e adicione ao PATH antes de executar este script." -ForegroundColor Yellow
        Write-Host "  Download: https://ffmpeg.org/download.html" -ForegroundColor DarkGray
        return $false
    }
    Write-Host "  FFmpeg encontrado: $($ffmpeg.Source)" -ForegroundColor DarkGray
    return $true
}

# ============================================================================
# FUNCOES DO PIPELINE
# ============================================================================

function New-ProjectStructure {
    <#
    .SYNOPSIS
        Cria a estrutura de pastas do projeto.

    .PARAMETER ProjectName
        Nome do projeto (ex.: cristiano-mansao).

    .OUTPUTS
        [hashtable] com os caminhos de cada subpasta.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProjectName
    )

    $dataHoje    = Get-Date -Format "dd-MM-yyyy"
    $nomePasta   = "$ProjectName+$dataHoje"
    $pastaRaiz   = Join-Path $ProjetosBase $nomePasta

    # Subpastas conforme especificacao
    $pastas = @{
        Raiz        = $pastaRaiz
        AudioFinal  = Join-Path $pastaRaiz "AUDIO FINAL"
        Transcricao = Join-Path $pastaRaiz "TRANSCRICAO"
        Video       = Join-Path $pastaRaiz "VIDEO"
        Clipes      = Join-Path $pastaRaiz "CLIPES"
    }

    # Criar todas as pastas
    foreach ($key in $pastas.Keys) {
        $caminho = $pastas[$key]
        if (-not (Test-Path $caminho)) {
            New-Item -ItemType Directory -Path $caminho -Force | Out-Null
        }
    }

    return $pastas
}

function Get-TikTokTranscription {
    <#
    .SYNOPSIS
        Transcreve o audio/video usando a API da AssemblyAI.

    .DESCRIPTION
        1. Faz upload do arquivo para a AssemblyAI.
        2. Envia requisicao de transcricao.
        3. Faz polling ate status 'completed' ou 'error'.
        4. Retorna o texto transcrito.

    .PARAMETER FilePath
        Caminho do arquivo de video/audio a ser transcrito.

    .OUTPUTS
        [string] Texto da transcricao, ou $null em caso de erro.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$FilePath
    )

    $baseUrl = "https://api.assemblyai.com/v2"
    $headers = @{
        "Authorization" = $AssemblyAI_ApiKey
        "Content-Type"  = "application/octet-stream"
    }

    # ----- Etapa A: Upload do arquivo -----
    Write-Host "    Fazendo upload do arquivo para AssemblyAI..." -ForegroundColor DarkGray

    try {
        $fileBytes   = [System.IO.File]::ReadAllBytes($FilePath)
        $uploadResp  = Invoke-RestMethod `
            -Uri     "$baseUrl/upload" `
            -Method  Post `
            -Headers $headers `
            -Body    $fileBytes `
            -TimeoutSec 300 `
            -ErrorAction Stop
    }
    catch {
        Write-Host "    [ERRO] Falha no upload para AssemblyAI." -ForegroundColor Red
        Write-Host "    Detalhes: $($_.Exception.Message)" -ForegroundColor DarkRed
        return $null
    }

    $uploadUrl = $uploadResp.upload_url
    if (-not $uploadUrl) {
        Write-Host "    [ERRO] Resposta de upload nao contem 'upload_url'." -ForegroundColor Red
        return $null
    }

    $urlPreview = $uploadUrl.Substring(0, [Math]::Min(80, $uploadUrl.Length))
    Write-Host "    Upload concluido. URL: $urlPreview..." -ForegroundColor DarkGray

    # ----- Etapa B: Solicitar transcricao -----
    Write-Host "    Solicitando transcricao..." -ForegroundColor DarkGray

    $transcriptHeaders = @{
        "Authorization" = $AssemblyAI_ApiKey
        "Content-Type"  = "application/json"
    }

    $transcriptBody = @{
        audio_url = $uploadUrl
    } | ConvertTo-Json

    try {
        $transcriptResp = Invoke-RestMethod `
            -Uri     "$baseUrl/transcript" `
            -Method  Post `
            -Headers $transcriptHeaders `
            -Body    $transcriptBody `
            -TimeoutSec 60 `
            -ErrorAction Stop
    }
    catch {
        Write-Host "    [ERRO] Falha ao solicitar transcricao." -ForegroundColor Red
        Write-Host "    Detalhes: $($_.Exception.Message)" -ForegroundColor DarkRed
        return $null
    }

    $transcriptId = $transcriptResp.id
    if (-not $transcriptId) {
        Write-Host "    [ERRO] Resposta nao contem 'id' da transcricao." -ForegroundColor Red
        return $null
    }

    Write-Host "    Transcricao solicitada (ID: $transcriptId). Aguardando processamento..." -ForegroundColor DarkGray

    # ----- Etapa C: Polling ate completar -----
    $pollingHeaders = @{
        "Authorization" = $AssemblyAI_ApiKey
    }

    $maxAttempts = 120    # Maximo de 10 minutos (120 x 5s)
    $attempt     = 0

    while ($attempt -lt $maxAttempts) {
        Start-Sleep -Seconds 5
        $attempt++

        try {
            $statusResp = Invoke-RestMethod `
                -Uri     "$baseUrl/transcript/$transcriptId" `
                -Method  Get `
                -Headers $pollingHeaders `
                -TimeoutSec 30 `
                -ErrorAction Stop
        }
        catch {
            Write-Host "    [AVISO] Erro ao verificar status (tentativa $attempt). Tentando novamente..." -ForegroundColor Yellow
            continue
        }

        $status = $statusResp.status

        if ($status -eq "completed") {
            Write-Host "    Transcricao concluida com sucesso!" -ForegroundColor Green
            return $statusResp.text
        }
        elseif ($status -eq "error") {
            Write-Host "    [ERRO] A transcricao falhou na AssemblyAI." -ForegroundColor Red
            Write-Host "    Erro: $($statusResp.error)" -ForegroundColor DarkRed
            return $null
        }
        else {
            # Status ainda em processamento (queued, processing)
            if ($attempt % 6 -eq 0) {
                # Atualizar a cada 30 segundos para nao poluir o console
                $minutos = [math]::Round($attempt * 5 / 60, 1)
                Write-Host "    Status: $status (aguardando... $minutos min)" -ForegroundColor DarkGray
            }
        }
    }

    Write-Host "    [ERRO] Timeout - a transcricao nao completou em 10 minutos." -ForegroundColor Red
    return $null
}

function New-ElevenLabsNarration {
    <#
    .SYNOPSIS
        Gera narracao em audio a partir de texto, usando a API da ElevenLabs (TTS).

    .PARAMETER Text
        Texto a ser narrado.

    .PARAMETER OutputPath
        Caminho completo do arquivo de audio de saida (.mp3).

    .OUTPUTS
        [string] Caminho do arquivo salvo, ou $null em caso de erro.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Text,

        [Parameter(Mandatory)]
        [string]$OutputPath
    )

    $url = "https://api.elevenlabs.io/v1/text-to-speech/$ElevenLabs_VoiceId"

    $headers = @{
        "xi-api-key"   = $ElevenLabs_ApiKey
        "Content-Type" = "application/json; charset=utf-8"
        "Accept"       = "audio/mpeg"
    }

    $bodyJson = @{
        text           = $Text
        model_id       = "eleven_multilingual_v2"
        voice_settings = @{
            stability        = 0.5
            similarity_boost = 0.75
            style            = 0.0
            use_speaker_boost = $true
        }
    } | ConvertTo-Json -Depth 3

    # Forçar codificação UTF-8 para evitar que o PowerShell 5.1 envie como ISO-8859-1 e cause erro 400
    $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($bodyJson)

    Write-Host "    Enviando texto para ElevenLabs TTS..." -ForegroundColor DarkGray
    Write-Host "    Tamanho do texto: $($Text.Length) caracteres" -ForegroundColor DarkGray

    try {
        # Invoke-RestMethod nao funciona bem com respostas binarias,
        # entao usamos Invoke-WebRequest e salvamos o conteudo manualmente.
        $response = Invoke-WebRequest `
            -Uri         $url `
            -Method      Post `
            -Headers     $headers `
            -ContentType "application/json; charset=utf-8" `
            -Body        $bodyBytes `
            -TimeoutSec  300 `
            -UseBasicParsing `
            -ErrorAction Stop

        # Salvar os bytes do audio
        [System.IO.File]::WriteAllBytes($OutputPath, $response.Content)
    }
    catch {
        Write-Host "    [ERRO] Falha ao gerar narracao via ElevenLabs." -ForegroundColor Red
        Write-Host "    Detalhes: $($_.Exception.Message)" -ForegroundColor DarkRed
        
        # Tentar extrair a mensagem de erro exata da API
        if ($_.ErrorDetails -and $_.ErrorDetails.Message) {
            Write-Host "    Erro da API: $($_.ErrorDetails.Message)" -ForegroundColor DarkRed
        }
        elseif ($_.Exception.Response) {
            try {
                $errStream = $_.Exception.Response.GetResponseStream()
                $reader = New-Object System.IO.StreamReader($errStream)
                Write-Host "    Erro da API: $($reader.ReadToEnd())" -ForegroundColor DarkRed
            } catch { }
        }
        return $null
    }

    # Validar arquivo gerado
    if (-not (Test-Path $OutputPath)) {
        Write-Host "    [ERRO] Arquivo de audio nao foi criado." -ForegroundColor Red
        return $null
    }

    $fileSize = (Get-Item $OutputPath).Length
    if ($fileSize -lt 1000) {
        $fileSizeKB = [math]::Round($fileSize / 1024, 1)
        Write-Host "    [AVISO] Arquivo de audio muito pequeno ($fileSizeKB KB). Verifique se a API retornou audio valido." -ForegroundColor Yellow
    }

    $fileSizeMB = [math]::Round($fileSize / 1048576, 2)
    Write-Host "    Narracao gerada com sucesso ($fileSizeMB MB)" -ForegroundColor Green

    return $OutputPath
}

function Remove-AudioSilence {
    <#
    .SYNOPSIS
        Remove trechos de silencio de um arquivo de audio usando FFmpeg.

    .PARAMETER InputPath
        Caminho do arquivo de audio de entrada.

    .PARAMETER OutputPath
        Caminho do arquivo de audio de saida (sem silencios).

    .OUTPUTS
        [string] Caminho do arquivo de saida, ou $null em caso de erro.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$InputPath,

        [Parameter(Mandatory)]
        [string]$OutputPath
    )

    # Filtro silenceremove do FFmpeg:
    #   start_periods=1          - remove silencio no inicio
    #   start_duration=0.1       - minimo de 0.1s de silencio no inicio para remover
    #   start_threshold=-45dB    - limiar de volume para considerar silencio
    #   stop_periods=-1          - remove todos os trechos de silencio internos
    #   stop_duration=0.3        - so remove silencio interno se > 0.3s
    #   stop_threshold=-45dB     - mesmo limiar para silencio interno
    $filtro = 'silenceremove=start_periods=1:start_duration=0.1:start_threshold=-45dB:stop_periods=-1:stop_duration=0.3:stop_threshold=-45dB'

    Write-Host "    Executando FFmpeg para remover silencios..." -ForegroundColor DarkGray

    $stderrLog = Join-Path $env:TEMP "ffmpeg_stderr.log"
    $argString = "-i `"$InputPath`" -af `"$filtro`" -y `"$OutputPath`""

    try {
        $process = Start-Process -FilePath "ffmpeg" `
            -ArgumentList $argString `
            -NoNewWindow `
            -Wait `
            -PassThru `
            -RedirectStandardError $stderrLog

        if ($process.ExitCode -ne 0) {
            $errorText = ""
            if (Test-Path $stderrLog) {
                $errorText = Get-Content $stderrLog -Raw -ErrorAction SilentlyContinue
            }
            Write-Host "    [ERRO] FFmpeg retornou codigo de saida $($process.ExitCode)." -ForegroundColor Red
            if ($errorText) {
                # Mostrar apenas as ultimas linhas relevantes
                $linhas = $errorText -split "`n" | Where-Object { $_ -match "Error|error|Invalid" } | Select-Object -Last 3
                foreach ($l in $linhas) {
                    Write-Host "    $l" -ForegroundColor DarkRed
                }
            }
            return $null
        }
    }
    catch {
        Write-Host "    [ERRO] Falha ao executar FFmpeg." -ForegroundColor Red
        Write-Host "    Detalhes: $($_.Exception.Message)" -ForegroundColor DarkRed
        return $null
    }

    # Validar arquivo de saida
    if (-not (Test-Path $OutputPath)) {
        Write-Host "    [ERRO] Arquivo de saida do FFmpeg nao foi criado." -ForegroundColor Red
        return $null
    }

    $tamanhoOriginal = (Get-Item $InputPath).Length
    $tamanhoFinal    = (Get-Item $OutputPath).Length
    $reducao         = [math]::Round((1 - $tamanhoFinal / $tamanhoOriginal) * 100, 1)
    $tamOrigMB       = [math]::Round($tamanhoOriginal / 1048576, 2)
    $tamFinMB        = [math]::Round($tamanhoFinal / 1048576, 2)

    Write-Host "    Silencios removidos com sucesso!" -ForegroundColor Green
    Write-Host "    Reducao de tamanho: ${reducao}% ($tamOrigMB MB -> $tamFinMB MB)" -ForegroundColor DarkGray

    return $OutputPath
}

# ============================================================================
# FLUXO PRINCIPAL
# ============================================================================

function Start-Pipeline {
    <#
    .SYNOPSIS
        Executa o pipeline completo de criacao de projeto.
    #>

    Clear-Host
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "  PIPELINE DE PROJETO TIKTOK" -ForegroundColor Cyan
    Write-Host "  $(Get-Date -Format 'dd/MM/yyyy HH:mm')" -ForegroundColor DarkGray
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host ""

    # ----- Verificar pre-requisitos -----
    Write-Host "[0/6] Verificando pre-requisitos..." -ForegroundColor White
    if (-not (Test-Prerequisites)) {
        return
    }
    Write-Host ""

    # ----- Entrada do usuario -----
    $linkTikTok = Read-Host "  Informe o link do TikTok (video principal)"
    if ([string]::IsNullOrWhiteSpace($linkTikTok)) {
        Write-Host "  [ERRO] Nenhum link informado. Abortando." -ForegroundColor Red
        return
    }

    $nomeProjeto = Read-Host "  Informe o nome do projeto (ex.: cristiano-mansao)"
    if ([string]::IsNullOrWhiteSpace($nomeProjeto)) {
        Write-Host "  [ERRO] Nenhum nome de projeto informado. Abortando." -ForegroundColor Red
        return
    }

    # Sanitizar nome do projeto (remover caracteres invalidos para nomes de pasta)
    $nomeProjeto = $nomeProjeto -replace '[\\/:*?"<>|]', '-'
    $nomeProjeto = $nomeProjeto.Trim()

    Write-Host ""
    Write-Host "  Projeto : $nomeProjeto" -ForegroundColor White
    Write-Host "  Link    : $linkTikTok" -ForegroundColor White
    Write-Host ""

    # ==================================================================
    # ETAPA 1/6 - Criar estrutura de pastas
    # ==================================================================
    Write-Host "[1/6] Criando estrutura de pastas..." -ForegroundColor Yellow

    $pastas = New-ProjectStructure -ProjectName $nomeProjeto

    Write-Host "  Pasta do projeto: $($pastas.Raiz)" -ForegroundColor Green
    foreach ($key in @("Video", "Transcricao", "AudioFinal", "Clipes")) {
        $leafName = Split-Path $pastas[$key] -Leaf
        Write-Host "    > $leafName/" -ForegroundColor DarkGray
    }
    Write-Host ""

    # ==================================================================
    # ETAPA 2/6 - Baixar video do TikTok
    # ==================================================================
    Write-Host "[2/6] Baixando video do TikTok..." -ForegroundColor Yellow

    $nomeArquivoVideo = "$nomeProjeto.mp4"
    $caminhoVideo     = Join-Path $pastas.Video $nomeArquivoVideo

    $resultado = Download-TikTokVideo -Url $linkTikTok -OutputPath $caminhoVideo

    if (-not $resultado) {
        Write-Host "  [ERRO FATAL] Falha no download do video. Pipeline abortado." -ForegroundColor Red
        return
    }
    Write-Host ""

    # ==================================================================
    # ETAPA 3/6 - Transcrever audio com AssemblyAI
    # ==================================================================
    Write-Host "[3/6] Transcrevendo audio com AssemblyAI..." -ForegroundColor Yellow

    $textoTranscricao = Get-TikTokTranscription -FilePath $caminhoVideo

    if (-not $textoTranscricao) {
        Write-Host "  [ERRO FATAL] Falha na transcricao. Pipeline abortado." -ForegroundColor Red
        return
    }

    # Salvar transcricao em arquivo
    $caminhoTranscricao = Join-Path $pastas.Transcricao "transcricao.txt"
    $textoTranscricao | Out-File -FilePath $caminhoTranscricao -Encoding UTF8

    Write-Host "  Transcricao salva em: $caminhoTranscricao" -ForegroundColor Green
    $previaLen = [Math]::Min(150, $textoTranscricao.Length)
    $previa = $textoTranscricao.Substring(0, $previaLen)
    Write-Host "  Previa: $previa..." -ForegroundColor DarkGray
    Write-Host ""

    # ==================================================================
    # ETAPA 4/6 - Gerar narracao com ElevenLabs
    # ==================================================================
    Write-Host "[4/6] Gerando narracao com ElevenLabs..." -ForegroundColor Yellow

    $caminhoAudioBruto = Join-Path $pastas.AudioFinal "audio_bruto.mp3"

    $resultadoNarracao = New-ElevenLabsNarration -Text $textoTranscricao -OutputPath $caminhoAudioBruto

    if (-not $resultadoNarracao) {
        Write-Host "  [ERRO FATAL] Falha na geracao da narracao. Pipeline abortado." -ForegroundColor Red
        return
    }
    Write-Host ""

    # ==================================================================
    # ETAPA 5/6 - Remover silencios do audio
    # ==================================================================
    Write-Host "[5/6] Removendo silencios do audio..." -ForegroundColor Yellow

    $caminhoAudioFinal = Join-Path $pastas.AudioFinal "${nomeProjeto}_final.mp3"

    $resultadoSilencio = Remove-AudioSilence -InputPath $caminhoAudioBruto -OutputPath $caminhoAudioFinal

    if (-not $resultadoSilencio) {
        Write-Host "  [AVISO] Falha ao remover silencios. O audio bruto sera mantido." -ForegroundColor Yellow
        $caminhoAudioFinal = $caminhoAudioBruto
    }
    Write-Host ""

    # ==================================================================
    # ETAPA 6/6 - Resumo final
    # ==================================================================
    Write-Host "[6/6] Pipeline concluido!" -ForegroundColor Green
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "  RESUMO DO PROJETO" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  Projeto      : $nomeProjeto" -ForegroundColor White
    Write-Host "  Pasta        : $($pastas.Raiz)" -ForegroundColor White
    Write-Host ""
    Write-Host "  Arquivos gerados:" -ForegroundColor White
    Write-Host "    Video        : $caminhoVideo" -ForegroundColor DarkGray
    Write-Host "    Transcricao  : $caminhoTranscricao" -ForegroundColor DarkGray
    Write-Host "    Audio bruto  : $caminhoAudioBruto" -ForegroundColor DarkGray
    Write-Host "    Audio final  : $caminhoAudioFinal" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "  A pasta CLIPES/ esta vazia e pronta para o Script 2 (baixar_clipes.ps1)." -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Cyan
}

# ============================================================================
# PONTO DE ENTRADA
# ============================================================================
while ($true) {
    Start-Pipeline
    
    Write-Host ""
    $resposta = Read-Host "  Deseja processar outro video/projeto? (S/N)"
    if ($resposta -notmatch "^[Ss](im)?$") {
        Write-Host ""
        Write-Host "  Encerrando pipeline..." -ForegroundColor DarkGray
        Start-Sleep -Seconds 1
        break
    }
}
