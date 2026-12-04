# Statusline per Claude Code — avvio dell'installazione

Istruzioni per Claude. Installano la statusline su questo computer, oppure aggiornano o riparano quella che c'è.
Repository: https://github.com/PublioPapinioStazio/ClaudeCodeStatusline

1. **Lavora sul testo esatto di questo file.** Se lo hai letto con uno strumento che riassume o riscrive le pagine
   (es. WebFetch), prima scaricalo così com'è e rileggilo:
   `curl -fsSL https://raw.githubusercontent.com/PublioPapinioStazio/ClaudeCodeStatusline/main/install.md`

2. **Scarica l'ultima versione** in una cartella temporanea nuova e verifica gli hash, con UNO dei due blocchi qui
   sotto, copiato senza modifiche. Non scrivere ancora nulla nella configurazione di Claude Code. Il blocco deve
   finire con `OK release <N> in <cartella>`; se finisce con `ERRORE`, fermati e riferisci il messaggio all'utente.

   Con bash (Linux, macOS, WSL, oppure Git Bash su Windows):

   ```bash
   base=https://raw.githubusercontent.com/PublioPapinioStazio/ClaudeCodeStatusline
   d=$(mktemp -d "${TMPDIR:-/tmp}/statusline-release.XXXXXX") || exit 1
   get() { if command -v curl >/dev/null 2>&1; then curl -fsSL --retry 2 -o "$2" "$1"; else wget -q -O "$2" "$1"; fi; }
   sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
   get "$base/main/manifest" "$d/manifest" || { echo "ERRORE: manifest non scaricabile"; exit 1; }
   v=$(sed -n 's/^version=\([0-9][0-9]*\)$/\1/p' "$d/manifest")
   [ -n "$v" ] || { echo "ERRORE: manifest senza versione"; exit 1; }
   get "$base/v$v/manifest" "$d/manifest" && get "$base/v$v/manifest.sig" "$d/manifest.sig" ||
     { echo "ERRORE: release $v non scaricabile"; exit 1; }
   err=0
   while read -r k h f; do
     [ "$k" = sha256 ] || continue
     mkdir -p "$d/$(dirname "$f")"
     get "$base/v$v/$f" "$d/$f" && [ "$(sha "$d/$f")" = "$h" ] || { echo "ERRORE: $f non scaricato o con hash diverso"; err=1; }
   done < "$d/manifest"
   [ "$err" = 0 ] && echo "OK release $v in $d"
   ```

   Con PowerShell (Windows senza Git Bash):

   ```powershell
   $ErrorActionPreference = 'Stop'
   $base = 'https://raw.githubusercontent.com/PublioPapinioStazio/ClaudeCodeStatusline'
   $d = Join-Path $env:TEMP ('statusline-release-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
   New-Item -ItemType Directory $d | Out-Null
   function Get-File($url, $out) {
     $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
     if (Test-Path $curl) { & $curl -fsSL --retry 2 -o $out $url; if ($LASTEXITCODE -ne 0) { throw "download non riuscito: $url" } }
     else { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $out }
   }
   Get-File "$base/main/manifest" (Join-Path $d 'manifest')
   $v = $null
   foreach ($l in Get-Content (Join-Path $d 'manifest')) { if ($l -match '^version=(\d+)$') { $v = $Matches[1] } }
   if (-not $v) { throw 'ERRORE: manifest senza versione' }
   Get-File "$base/v$v/manifest" (Join-Path $d 'manifest')
   Get-File "$base/v$v/manifest.sig" (Join-Path $d 'manifest.sig')
   $err = 0
   foreach ($l in Get-Content (Join-Path $d 'manifest')) {
     if ($l -notmatch '^sha256 ([0-9a-f]{64}) (\S+)$') { continue }
     $h = $Matches[1]; $f = $Matches[2]
     $out = Join-Path $d ($f -replace '/', '\')
     New-Item -ItemType Directory -Force (Split-Path $out -Parent) | Out-Null
     Get-File "$base/v$v/$f" $out
     if ((Get-FileHash -Algorithm SHA256 $out).Hash.ToLower() -ne $h) { "ERRORE: $f con hash diverso"; $err = 1 }
   }
   if ($err -eq 0) { "OK release $v in $d" }
   ```

3. **Apri `setup.md`** nella cartella stampata al punto 2. Leggilo per intero con lo strumento di lettura dei file,
   non dal web, e segui la procedura dall'inizio. Quella cartella è il `RELEASE_DIR` di cui parla la procedura.
