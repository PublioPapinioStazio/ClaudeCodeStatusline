# Statusline per Claude Code

## 1. Prima installazione

In Claude Code scrivi:

    esegui le istruzioni di https://raw.githubusercontent.com/PublioPapinioStazio/ClaudeCodeStatusline/main/install.md

Claude installa tutto: tu approvi i permessi e rispondi alle eventuali domande.

## 2. Reinstallare se qualcosa va storto

Stesso comando del punto 1: la procedura riconosce l'installazione esistente e la ripara.

## 3. Solo notifica degli aggiornamenti

Crea un file vuoto `statusline-update.ask` nella cartella di Claude Code (`~/.claude`, oppure quella indicata da
`CLAUDE_CONFIG_DIR`):

    Windows (PowerShell):    New-Item "$env:USERPROFILE\.claude\statusline-update.ask"
    Linux / macOS / WSL:     touch ~/.claude/statusline-update.ask

Quando esce una nuova versione la statusline mostra `↑v<N>` (es. `↑v4`); per installarla scrivi in Claude
"aggiornati la statusline", oppure il comando `/statusline-update`. Cancella il file per tornare all'aggiornamento
automatico.

## 4. Disattivare la ricerca degli aggiornamenti

Come al punto 3, ma con il file `statusline-update.stop`. Cancellalo per riattivarla.
