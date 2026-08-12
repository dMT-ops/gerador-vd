# 🎬 Criador de Vídeo — Pipeline TikTok

Pipeline automatizado de produção de conteúdo baseado em vídeos do TikTok.

## 📋 O que faz?

### Script 1 — Pipeline de Projeto (`pipeline_projeto.ps1`)
1. Recebe um link do TikTok + nome do projeto
2. Cria estrutura de pastas organizada
3. Baixa o vídeo sem marca d'água (via TikWM API)
4. Transcreve o áudio automaticamente (AssemblyAI)
5. Gera narração em áudio (ElevenLabs TTS)
6. Remove silêncios do áudio (FFmpeg)

### Script 2 — Downloader de Clipes (`baixar_clipes.ps1`)
1. Lista projetos existentes
2. Baixa vídeos do TikTok como clipes dentro da pasta CLIPES/ do projeto selecionado
3. Nomenclatura automática: `clipe_001.mp4`, `clipe_002.mp4`, etc.

## 🚀 Como usar

### 1. Clonar o repositório
```bash
git clone https://github.com/dMT-ops/criador-video.git
```

### 2. Configurar chaves de API
Copie o arquivo de exemplo e preencha com suas chaves:
```bash
cp .env.example .env
```

Edite o `.env` com suas chaves:
- **AssemblyAI** — para transcrição de áudio ([assemblyai.com](https://www.assemblyai.com/))
- **ElevenLabs** — para narração TTS ([elevenlabs.io](https://elevenlabs.io/))

### 3. Instalar dependências

- **FFmpeg** — necessário para manipulação de áudio
  - Download: [ffmpeg.org/download.html](https://ffmpeg.org/download.html)
  - Ou via winget: `winget install ffmpeg`

### 4. Executar

Abra o PowerShell e execute:

**Pipeline completo:**
```powershell
& "CAMINHO\ferramentas\pipeline_projeto.ps1"
```

**Baixar clipes:**
```powershell
& "CAMINHO\ferramentas\baixar_clipes.ps1"
```

Ou use os arquivos `.bat` na pasta `ferramentas/` para execução rápida.

## 📁 Estrutura

```
PROJETO/
├── ferramentas/           # Scripts e módulos
│   ├── pipeline_projeto.ps1    # Script principal
│   ├── baixar_clipes.ps1       # Downloader de clipes
│   ├── TikTokDownloader.psm1   # Módulo compartilhado
│   ├── Pipeline_Projeto.bat    # Atalho .bat
│   └── Baixar_Clipes.bat       # Atalho .bat
├── Projetos/              # Pastas dos projetos (não versionado)
│   └── nome-projeto+DD-MM-AAAA/
│       ├── VIDEO/
│       ├── TRANSCRICAO/
│       ├── AUDIO FINAL/
│       └── CLIPES/
├── Ultilitarios/          # Utilitários
├── .env                   # Chaves de API (NÃO commitado)
├── .env.example           # Modelo de configuração
└── .gitignore
```

## ⚠️ Aviso

Este projeto é para uso pessoal e educacional. Respeite os direitos autorais e termos de uso do TikTok.

## 📝 Autor

Diego — [@dMT-ops](https://github.com/dMT-ops)
