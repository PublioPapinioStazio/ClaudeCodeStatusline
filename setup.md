# Statusline per Claude Code — installazione, aggiornamento, riparazione

Questa procedura installa la statusline personalizzata descritta sotto, oppure aggiorna o ripara un'installazione
esistente. La esegue Claude, su richiesta dell'utente, e ci si arriva in due modi:

- da `install.md` (prompt "esegui le istruzioni di …/install.md"): prima installazione, migrazione da una vecchia
  installazione, riparazione;
- dall'updater, quando una nuova versione cambia la configurazione di Claude Code (`settings.json`): l'utente scrive
  "aggiornati la statusline" e `statusline-update.sh --apply` rimanda a questo file.

**`RELEASE_DIR`** è la cartella che contiene questo file. Lì c'è tutta la release, già scaricata: `manifest`,
`manifest.sig`, `allowed_signers`, i tre script e `selftest/`. **Gli script non si scrivono mai a mano:** li installa
l'updater copiandoli da `RELEASE_DIR`, dopo averli verificati (Passo 3).

Gli script sono **identici su Windows, Linux, WSL e macOS** (stessi file, byte per byte): la procedura qui sotto è
quella per Windows con Claude Code nativo; per Linux, WSL e macOS vedi l'**Appendice** in fondo.

**Questa procedura deve funzionare sia su una VM vergine sia su una macchina di lavoro reale** che ha già Git, WSL,
altri tool e magari una `statusLine` o degli hook già configurati. Regole non negoziabili:

- **Non modificare nulla che non sia strettamente necessario.** In particolare: non reinstallare Git se c'è già, non
  riscrivere il PATH se non serve, non sostituire configurazioni esistenti senza chiedere.
- **Idempotente:** rieseguire questa procedura sulla stessa macchina non deve creare hook duplicati né rompere nulla.
- **Reversibile:** ogni file modificato va salvato in backup, e al Passo 7 c'è la disinstallazione completa.
- Se un passo richiede una decisione dell'utente (sostituire una statusline esistente, installare software),
  **fermati e chiedi**. Non decidere al posto suo.

## Risultato atteso

Una statusline su una riga con questi segmenti separati da ` | `:

```
Fable 5 [xhigh] | tok:10.8k ctx:45% | 5h:12% [2h17m] 7d:34% [reset 30/10 18:00] | last cmd: 15:50:53
```

1. **Nome modello + effort** — bright cyan (un unico span di colore); l'effort corrente (es. `xhigh`) è tra parentesi quadre, estratto dal campo `effort.level` dello stdin; se il campo manca, niente parentesi (solo il nome del modello)
2. **tok:N ctx:P%** — segmento combinato token + contesto (un unico campo). Il conteggio token della sessione è humanized (es. `10.8k`, `1.2M`) ed è in **bianco brillante** (bright white, codice `97m`); la percentuale di contesto usato è colorata a soglia (verde <50, giallo 50–74, rosso ≥75); le etichette `tok:` e `ctx:` restano nel colore neutro dei separatori. Fallback: `tok:--` / `ctx:--` se il rispettivo dato manca; per i token c'è inoltre il fallback sul transcript JSONL quando il JSON di stdin non contiene i totali
3. **5h:N% [HhMMm] 7d:N% [reset GG/MM HH:MM]** (oppure `[reset tomorrow HH:MM]`, o il countdown `[HhMMm]` a 24 ore o meno dal reset) — percentuali di utilizzo dei rate limit sessione (5 ore) e settimanale, colorate a soglia (verde <50, giallo 50–74, rosso ≥75: le stesse soglie di `ctx`); l'intero segmento (separatori compresi) è omesso se i dati mancano. Ogni percentuale è seguita, tra parentesi quadre e nel colore neutro, dal reset della sua finestra, letto da `rate_limits.<finestra>.resets_at` (epoch Unix in secondi):
   - **5h** → countdown arrotondato per eccesso al minuto: ore senza zero iniziale e minuti a due cifre (`[2h17m]`, `[1h05m]`); sotto l'ora solo i minuti, senza zero iniziale (`[45m]`, `[7m]`, `[1m]` a meno di un minuto); `[0m]` se il reset è già passato. Senza la parola `reset`. Con `refreshInterval: 1` il countdown scala da solo minuto per minuto
   - **7d** → se mancano **24 ore o meno** al reset (24h00m compreso) o il reset è già passato: **lo stesso countdown della 5h**, identico in tutto (`[23h59m]`, `[5h30m]`, `[45m]`, `[0m]`). Oltre le 24 ore: data e ora **locali** del reset (`[reset 30/10 18:00]`); se il reset cade **domani** (giorno di calendario locale), al posto di `GG/MM` compare la parola inglese minuscola: `[reset tomorrow 20:00]`. Esempio: alle 14:30 un reset a 24h01m è `[reset tomorrow 14:31]`, uno a 24h esatte `[24h00m]`; alle 23:59 un reset alle 00:00 di dopodomani (24h01m) è già `GG/MM`. `[reset today HH:MM]` resta solo per il giorno da 25 ore del ritorno all'ora solare (ultima domenica di ottobre), l'unico in cui un reset di oggi può distare più di 24 ore (alle 00:30 un reset alle 23:59 è a 24h29m). "Domani" si calcola a partire da circa mezzogiorno di oggi, così i giorni da 23 o 25 ore del cambio dell'ora legale non lo spostano
   - se `resets_at` manca, è `null`, `0` o non numerico, la parentesi di quella finestra è omessa e il resto resta identico
4. **last cmd: HH:MM:SS** — etichetta `last cmd: ` nel colore neutro, orario in bright magenta — è l'orario ESATTO dell'ultimo comando inviato dall'utente, registrato da un hook `UserPromptSubmit`, e resta CONGELATO finché l'utente non invia il comando successivo (NON è un orologio vivo). Mostra `--:--:--` finché la sessione non riceve il primo comando. Contano **solo i prompt scritti dall'utente**: quelli che Claude Code genera da sé, come le notifiche di fine dei task in background, i resoconti dei subagent e i wakeup programmati, non spostano l'orario (vedi le Note).
5. **Notifiche degli aggiornamenti**, in fondo alla riga e solo quando servono, ognuna preceduta dal separatore ` | `:
   - `v<N> installed` — tutto nel colore neutro — per 30 secondi dopo che è stata installata la versione N, poi sparisce da sola;
   - `↑v<N>` — in bianco brillante (`97m`), separatore neutro — finché la versione N è disponibile ma aspetta l'utente (modalità solo notifica, oppure versione che richiede questa procedura).

   Esempio: `… | last cmd: 15:50:53 | v4 installed | ↑v5`. Senza notifiche la riga è identica a quella senza updater.

La statusline si ri-esegue ogni secondo (`refreshInterval: 1` in settings.json), anche a sessione ferma, così l'orario dell'ultimo comando compare entro un secondo dall'invio.

**Aggiornamenti automatici.** Un hook `SessionStart` (avvio con `claude` e ripresa con `claude --continue`) lancia
`statusline-update.sh --hook`. Al massimo una volta ogni 10 minuti per computer, l'hook controlla il repository
pubblico `https://github.com/PublioPapinioStazio/ClaudeCodeStatusline`. Le versioni che cambiano solo gli script si
installano da sole, dopo la verifica della firma, degli hash e un self-test. Le versioni che cambiano la configurazione
vengono solo annunciate. Due interruttori, file vuoti che l'utente crea a mano nella cartella di configurazione:
- `statusline-update.ask`: solo notifica; si aggiorna scrivendo a Claude "aggiornati la statusline", oppure il
  comando `/statusline-update`;
- `statusline-update.stop`: nessun controllo e nessuna notifica.

**Skill `statusline-update`.** L'updater mantiene la skill personale `<cfgDir>\skills\statusline-update\SKILL.md`:
la crea se manca e la rimette a posto se è cambiata, a ogni esecuzione. La sua descrizione è nel contesto di ogni
sessione di Claude Code. Così, quando l'utente chiede di aggiornare la statusline (o scrive `/statusline-update`),
Claude sa che deve lanciare `statusline-update.sh --apply` e come leggerne l'esito. Il testo di un hook `async` invece
non arriva a Claude: per questo l'hook di avvio non stampa niente.

Vincoli di design (già rispettati dagli script, non modificarli):
- Solo colori ANSI bright (codici 9x), niente dim (SGR 2) e niente blu/rosso/magenta scuri: la statusline deve restare leggibile anche sullo sfondo blu di PowerShell classico.
- Niente `jq` (Git Bash non lo include): solo `awk`.
- **Portabilità Windows/Linux/WSL/macOS:** il programma awk usa solo awk POSIX, quindi gira identico su gawk (Git for Windows), mawk (Debian/Ubuntu/Mint) e BWK awk (macOS). L'orologio per i reset (ora attuale, data/ora locale) lo fa bash con builtin (`EPOCHSECONDS`, `printf '%(...)T'`), perché l'awk di macOS non ha `systime()`/`strftime()`; con la `/bin/bash` 3.2 di macOS, che non ha quei builtin, ripiega su `date`. `LC_NUMERIC=C` evita che mawk con un locale italiano scriva `10,8k` invece di `10.8k`.
- Un solo processo esterno per il parsing. Su Windows ogni processo MSYS costa ~12–16 ms: è quello, non l'antivirus, il fattore dominante sul tempo di render. Il parsing in una singola passata di `awk` porta il render da ~0,85 s a ~0,08 s, che è ciò che rende sostenibile `refreshInterval: 1`. Le notifiche si leggono nello stesso awk, senza processi in più.

---

## Passo 0. Preflight: inventario, in sola lettura

**Non modificare niente in questo passo.** Serve a capire su che macchina sei prima di toccarla.

### 0a. Dove va la configurazione

```powershell
$cfgDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' }
"Config dir      : $cfgDir"
"USERPROFILE     : $env:USERPROFILE"
"Elevato         : " + ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
```

Usa `$cfgDir` per settings.json e per gli script. **Non dare per scontato `~/.claude`**: `CLAUDE_CONFIG_DIR` può spostarlo.

Nota: gli script usano comunque `${HOME:-$USERPROFILE}/.claude/statusline-state` per la cartella di stato. Va bene: statusline, hook e updater usano la stessa espressione, quindi concordano sempre tra loro, indipendentemente da `CLAUDE_CONFIG_DIR`.

Imposta anche `$releaseDir` = `RELEASE_DIR`, la cartella di questo file, e leggi versione e `setup` della release:

```powershell
$releaseDir = '<RELEASE_DIR>'
Get-Content (Join-Path $releaseDir 'manifest') | Where-Object { $_ -match '^(version|setup)=' }
```

### 0b. Risolvere Git Bash — NON usare `Get-Command bash`

**Questa è la trappola più importante su una macchina reale.** Se c'è WSL, `Get-Command bash` restituisce `C:\Windows\System32\bash.exe`, che è il launcher di WSL: filesystem diverso (`/mnt/c/...` invece di `/c/...`), `$HOME` diverso (`/home/<utente>`). Gli smoke test eseguiti lì darebbero risultati sbagliati o incomprensibili.

Risolvi per percorso e poi **valida** che sia davvero Git Bash:

```powershell
$cands = @(
  'C:\Program Files\Git\bin\bash.exe',
  'C:\Program Files (x86)\Git\bin\bash.exe',
  (Join-Path $env:LOCALAPPDATA 'Programs\Git\bin\bash.exe'),
  (Join-Path $env:LOCALAPPDATA 'Programs\PortableGit\bin\bash.exe'),
  (Join-Path $env:USERPROFILE 'scoop\apps\git\current\bin\bash.exe')
)
# deriva anche dalla posizione reale di git.exe (utile per install non standard)
$g = Get-Command git.exe -ErrorAction SilentlyContinue
if ($g) {
  $d = Split-Path $g.Source -Parent
  $cands += (Join-Path (Split-Path $d -Parent) 'bin\bash.exe')   # <root>\cmd\git.exe -> <root>\bin\bash.exe
  $cands += (Join-Path $d 'bash.exe')                            # git.exe sta già in <root>\bin
}
$found = $cands | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique
"Candidati trovati:"; $found | ForEach-Object { "  $_" }

# validazione: deve essere MSYS (Git Bash), non WSL, e awk deve essere GNU Awk
$bash = $null
foreach ($c in $found) {
  $o = (& $c -c 'uname -o; echo "HOME=$HOME"; awk --version 2>&1 | head -1') -join ' | '
  "  test $c  ->  $o"
  if ($o -match 'Msys' -and $o -match 'GNU Awk') { $bash = $c; break }
}
if ($bash) { "GIT BASH OK: $bash" } else { "GIT BASH NON DISPONIBILE" }
```

Atteso su Git Bash valido: `uname -o = Msys`, `HOME = /c/Users/<utente>`, `GNU Awk 5.x`.
Se `uname -o` dice `GNU/Linux` è WSL: **scartalo**, non è utilizzabile.

Da qui in avanti usa **sempre** `& $bash` con il percorso risolto. Non scrivere mai `C:\Program Files\Git\bin\bash.exe` a mano.

### 0c. Cosa esiste già

```powershell
$sj = Join-Path $cfgDir 'settings.json'
if (Test-Path $sj) {
  $c = Get-Content $sj -Raw | ConvertFrom-Json
  if ($null -ne $c.statusLine) { "statusLine esistente : " + $c.statusLine.command } else { "statusLine esistente : (nessuna)" }
  "refreshInterval      : " + $c.statusLine.refreshInterval
  "hooks esistenti      : " + (($c.hooks.PSObject.Properties.Name) -join ', ')
  foreach ($ev in @('UserPromptSubmit','SessionStart')) {
    if ($c.hooks.$ev) {
      "$ev gia' presente:"
      $c.hooks.$ev | ForEach-Object { $m = $_.matcher; $_.hooks | ForEach-Object { "    [$m] " + $_.command } }
    }
  }
} else { "settings.json assente: verra' creato" }
foreach ($f in @('statusline-command.sh','statusline-lastcmd-hook.sh','statusline-update.sh','statusline-version','statusline-update.ask','statusline-update.stop')) {
  $p = Join-Path $cfgDir $f
  if (Test-Path $p) { "$f : PRESENTE (" + (Get-Item $p).Length + " byte)" } else { "$f : assente" }
}
```

Lo scenario dipende da cosa c'è:

| `statusline-version` | `statusline-command.sh` | Scenario |
|---|---|---|
| presente | presente | **aggiornamento o riparazione** di un'installazione recente |
| assente | presente | **migrazione** da un'installazione precedente alla versione 1 (fatta con il vecchio `.md`) |
| assente | assente | **nuova installazione** |

La procedura è la stessa nei tre casi; cambia solo cosa dire all'utente alla fine.

### 0d. Strumenti per gli aggiornamenti

Con Git Bash (`& $bash -c '...'`):

```bash
for c in ssh-keygen curl wget sha256sum shasum; do printf '%-11s %s\n' "$c" "$(command -v "$c" || echo assente)"; done
ssh-keygen -Y verify 2>&1 | grep -qiE 'unknown option|illegal option' && echo "ssh-keygen SENZA -Y" || echo "ssh-keygen -Y: ok"
```

Servono `ssh-keygen` con `-Y` (OpenSSH ≥ 8.1), `curl` **o** `wget`, `sha256sum` **o** `shasum`. Git for Windows li
include tutti.

### 0e. Decisioni da prendere PRIMA di scrivere

Sulla base del preflight:

| Situazione rilevata | Cosa fare |
|---|---|
| Git Bash valido trovato | Salta il Passo 1. Non reinstallare niente. |
| Nessun Git Bash, ma `git.exe` esiste | **FERMATI e chiedi all'utente.** C'è un Git senza bash (MinGit, shim Scoop, Git di GitHub Desktop). Reinstallare Git for Windows sopra sovrascriverebbe i componenti e le opzioni che l'utente ha scelto. Proponi: (a) installare Git for Windows completo, (b) usare PortableGit affiancato (Passo 1b, non tocca il Git esistente). Lascia decidere. |
| Nessun Git e nessun bash | Passo 1. |
| `statusLine` già presente e diversa da questa | **FERMATI e chiedi.** Mostra all'utente il comando attuale e chiedi conferma prima di sostituirlo. |
| `UserPromptSubmit` o `SessionStart` già presenti con lo stesso comando | Non aggiungere nulla: è già configurato (idempotenza). |
| `UserPromptSubmit` o `SessionStart` già presenti con altri comandi | Fai il merge aggiungendo la voce, senza cancellare le altre. |
| Script della statusline già presenti | Vanno bene: il Passo 3 li salva in `statusline-backup` prima di sostituirli. |
| `statusline-update.ask` o `.stop` presenti | Lasciali: sono scelte dell'utente. |
| Manca uno strumento del Passo 0d | **FERMATI e chiedi** come installarlo. |

---

## Passo 1. Installare Git for Windows — SOLO se il Passo 0b non ha trovato nulla

### 1a. Con diritti di amministratore (installazione standard)

```powershell
$dl = $env:TEMP
try { $json = & C:\Windows\System32\curl.exe -sL -H "Accept: application/vnd.github+json" "https://api.github.com/repos/git-for-windows/git/releases/latest" }
catch { $json = (Invoke-WebRequest -UseBasicParsing -Uri "https://api.github.com/repos/git-for-windows/git/releases/latest").Content }
$rel = $json | ConvertFrom-Json
$asset = $rel.assets | Where-Object { $_.name -match '^Git-.*-64-bit\.exe$' } | Select-Object -First 1
$exe = Join-Path $dl $asset.name
if (Test-Path C:\Windows\System32\curl.exe) { & C:\Windows\System32\curl.exe -L --fail --retry 3 -o $exe $asset.browser_download_url }
else { Invoke-WebRequest -UseBasicParsing -Uri $asset.browser_download_url -OutFile $exe }

# VERIFICA OBBLIGATORIA prima di eseguire
"Size match : " + ((Get-Item $exe).Length -eq $asset.size)
Get-AuthenticodeSignature $exe | Select-Object Status, @{n='Signer';e={$_.SignerCertificate.Subject}} | Format-List
```

La firma deve risultare `Status: Valid` e il signer deve essere **`CN=Johannes Schindelin`** (maintainer di Git for Windows). Se non lo è, FERMATI e segnalalo all'utente: non eseguire il binario.

```powershell
$a = @('/VERYSILENT','/NORESTART','/NOCANCEL','/SP-','/SUPPRESSMSGBOXES',
       '/o:PathOption=Cmd','/o:CRLFOption=CRLFCommitAsIs','/o:BashTerminalOption=MinTTY','/o:EnableSymlinks=Disabled',
       '/COMPONENTS=icons,ext\shellhere,ext\guihere,assoc,assoc_sh,gitlfs')
$p = Start-Process -FilePath $exe -ArgumentList $a -Wait -PassThru
"ExitCode: " + $p.ExitCode
```

**Nota:** questa riga di comando fissa componenti e opzioni. È accettabile su un'installazione **nuova**; su una macchina che ha già Git sarebbe una modifica non richiesta — motivo per cui il Passo 0e ti impone di fermarti in quel caso.

**UAC:** l'installer Inno Setup si eleva da sé e installa in `C:\Program Files\Git`. Con `ConsentPromptBehaviorAdmin = 5` comparirà un prompt sul secure desktop: avvisa l'utente che deve cliccare "Sì". Non usare `/CURRENTUSER` sperando di evitarlo, viene ignorato.

### 1b. Senza diritti di amministratore, oppure per affiancare un Git esistente: PortableGit

Non richiede elevazione e non tocca nulla di preesistente.

```powershell
$asset = $rel.assets | Where-Object { $_.name -match '^PortableGit-.*-64-bit\.7z\.exe$' } | Select-Object -First 1
$exe = Join-Path $env:TEMP $asset.name
& C:\Windows\System32\curl.exe -L --fail --retry 3 -o $exe $asset.browser_download_url
"Size match : " + ((Get-Item $exe).Length -eq $asset.size)
Get-AuthenticodeSignature $exe | Select-Object Status, @{n='Signer';e={$_.SignerCertificate.Subject}} | Format-List
# stesse verifiche obbligatorie di sopra, poi:
$dest = Join-Path $env:LOCALAPPDATA 'Programs\PortableGit'
& $exe "-o$dest" -y
"bash: " + (Test-Path (Join-Path $dest 'bin\bash.exe'))
```

Se `bash` si comporta in modo strano, esegui una volta `$dest\post-install.bat`.
Con PortableGit il Passo 2 (`CLAUDE_CODE_GIT_BASH_PATH`) è **obbligatorio**.

Dopo l'installazione, **ripeti il Passo 0b** per risolvere e validare `$bash`, e il Passo 0d.

---

## Passo 2. Assicurarsi che Claude Code trovi Git Bash

Claude Code su Windows risolve Git Bash con questo ordine esatto (estratto dal binario, versione 2.1.x):

1. la variabile d'ambiente **`CLAUDE_CODE_GIT_BASH_PATH`**, se punta a un file esistente il cui nome è `bash.exe`, `sh.exe`, `bash` o `sh` (altrimenti la ignora con un warning);
2. `C:\Program Files\Git\bin\bash.exe`;
3. `C:\Program Files (x86)\Git\bin\bash.exe`;
4. la posizione di `git` nel PATH, risalendo di due livelli: `<dir di git.exe>\..\..\bin\bash.exe`.

Conseguenza pratica: **se Git non è in una di quelle due cartelle `Program Files`, Claude Code molto probabilmente non lo trova**, perché il punto 4 funziona solo se `git.exe` sta in `<root>\cmd`. Non funziona con gli shim di Scoop (`~\scoop\shims\git.exe`) né quando il primo `git` del PATH è `<root>\bin\git.exe`. In quei casi statusline e hook non partono e non c'è nessun errore evidente.

Quindi:

```powershell
$std = @('C:\Program Files\Git\bin\bash.exe','C:\Program Files (x86)\Git\bin\bash.exe')
if ($std -notcontains $bash) {
  [Environment]::SetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH', $bash, 'User')
  "Impostata CLAUDE_CODE_GIT_BASH_PATH = $bash (serve un riavvio della sessione per averne effetto)"
} else {
  "Git Bash e' in una posizione standard: nessuna variabile necessaria."
}
```

### PATH: opzionale, e per default NON farlo

L'installer aggiunge solo `Git\cmd` (che contiene `git.exe`, **non** `bash.exe`). Aggiungere `Git\bin` al PATH **non è necessario** perché la statusline funzioni: Claude Code invoca Git Bash direttamente col percorso risolto, e il comando `bash …` in settings.json viene poi eseguito *dentro* Git Bash, dove `bash` sta in `/usr/bin`. Verificato sul campo: l'hook funziona anche in un processo Claude Code avviato prima che `Git\bin` fosse nel PATH.

Serve solo per comodità, se vuoi digitare `bash` da PowerShell. Se decidi di farlo, **attenzione all'ordine**: `Git\bin` contiene anche un `git.exe`, quindi metterlo prima di `Git\cmd` fa sì che `git` risolva a `Git\bin\git.exe` e **rompe il punto 4** della risoluzione automatica sopra. Su una macchina di lavoro, saltalo: nei test usa `& $bash`.

---

## Passo 3. Installare i file della release

Lo fa l'updater della release stessa, con `--install`. Prima verifica la firma del manifest con la chiave pubblica
che arriva con la release, poi lo SHA-256 di ogni file e la sintassi degli script. Infine fa un self-test della
statusline e dell'hook. Solo se tutto passa:
- salva i file attuali in `<cfgDir>\statusline-backup\`;
- copia `statusline-command.sh`, `statusline-lastcmd-hook.sh`, `statusline-update.sh` e la chiave pubblica
  (`statusline-allowed-signers`) con una sostituzione atomica;
- scrive `statusline-version`.

Se una verifica fallisce non tocca niente.

```powershell
New-Item -ItemType Directory -Force $cfgDir | Out-Null
$cfgU = $cfgDir -replace '\\','/'
$relU = $releaseDir -replace '\\','/'
& $bash -c "cp '$relU/statusline-update.sh' '$cfgU/.statusline-update.setup.sh' && bash '$cfgU/.statusline-update.setup.sh' --install '$relU'; rc=`$?; rm -f '$cfgU/.statusline-update.setup.sh'; echo exit=`$rc"
```

Atteso: `Installata la versione <N> della statusline (prima: <M>).` e `exit=0` (`<M>` è `0` per una nuova
installazione o una migrazione). Se compare `Installazione non riuscita: …`, **FERMATI** e riferisci il messaggio
all'utente: non copiare i file a mano.

Gli script non vanno mai aperti e risalvati con un editor: devono restare LF, senza BOM, identici alla release.
L'updater controlla gli hash a ogni installazione.

## Passo 4. settings.json — merge non distruttivo e idempotente

**Backup prima di tutto:**

```powershell
$sj = Join-Path $cfgDir 'settings.json'
if (Test-Path $sj) { Copy-Item $sj "$sj.bak-$(Get-Date -Format yyyyMMdd-HHmmss)" }
```

Le chiavi da avere, con il percorso home REALE della macchina e slash in avanti:

```json
"statusLine": {
  "type": "command",
  "command": "bash C:/Users/<UTENTE>/.claude/statusline-command.sh",
  "refreshInterval": 1
},
"hooks": {
  "UserPromptSubmit": [
    {
      "hooks": [
        {
          "type": "command",
          "command": "bash C:/Users/<UTENTE>/.claude/statusline-lastcmd-hook.sh",
          "async": true,
          "timeout": 10
        }
      ]
    }
  ],
  "SessionStart": [
    {
      "matcher": "startup|resume",
      "hooks": [
        {
          "type": "command",
          "command": "bash C:/Users/<UTENTE>/.claude/statusline-update.sh --hook",
          "async": true,
          "timeout": 120
        }
      ]
    }
  ]
}
```

Regole di merge:
- Sostituisci `C:/Users/<UTENTE>/.claude` con `$cfgDir` reale, in slash avanti, in TUTTI e tre i comandi.
- **Percorsi ASSOLUTI obbligatori**: non usare `~`, perché la shell che lancia il comando non lo espande e la statusline smetterebbe di funzionare a seconda della cartella da cui si avvia Claude Code.
- Tocca **solo** `statusLine`, `hooks.UserPromptSubmit` e `hooks.SessionStart`. Tutte le altre chiavi vanno lasciate identiche.
- Se `statusLine` esiste già con un comando diverso: **hai già chiesto conferma al Passo 0e**. Senza conferma esplicita, non sostituirla.
- Se `hooks.UserPromptSubmit` o `hooks.SessionStart` non esistono, creali. Se esistono, **aggiungi** la voce senza toccare le altre.
- Se esiste già una voce con lo **stesso** comando, non aggiungerne una seconda: l'hook girerebbe due volte. Questa è la regola che rende la procedura rieseguibile. In una migrazione `statusLine` e `UserPromptSubmit` ci sono già con gli stessi comandi: si aggiunge solo `SessionStart`.
- `SessionStart` ha `matcher` `startup|resume`: il controllo parte all'avvio (`claude`) e alla ripresa (`claude --continue`, `--resume`), non dopo `/clear` o una compattazione.
- Deve stare nel settings.json a livello **utente**, non di progetto, così vale per ogni sessione in qualsiasi cartella.
- Dopo la modifica valida il JSON: `Get-Content $sj -Raw | ConvertFrom-Json`. Un settings.json malformato disabilita silenziosamente TUTTE le impostazioni del file.

Su `refreshInterval`: con la variante awk il render costa ~0,08 s, quindi `1` è sostenibile (~8% di un core). Se il Passo 5 misurasse un render sopra i ~0,3 s, alza `refreshInterval` a `3` invece di degradare la statusline. Su un portatile a batteria, `3` è una scelta ragionevole comunque: dillo all'utente e lascia decidere.

## Passo 5. Verifica (obbligatoria)

Esegui da Git Bash (`& $bash` con uno script temporaneo, nella cartella temporanea di sistema). I test usano una
**HOME temporanea**: non sporcano la cartella di stato vera e non mostrano notifiche nelle sessioni aperte. `CFG` è
`$cfgDir` in slash avanti.

```bash
CFG='<cfgDir in slash avanti>'
TH=$(mktemp -d) || exit 1
export HOME="$TH"

# Test 1: hook — stdout DEVE essere vuoto, e deve creare il file .lastcmd con l'ora corrente
printf '%s' '{"session_id":"t-hook","hook_event_name":"UserPromptSubmit","prompt":"ciao"}' | bash "$CFG/statusline-lastcmd-hook.sh"
echo "exit=$?"
cat "$HOME/.claude/statusline-state/t-hook.lastcmd"; date +%H:%M:%S

# Test 1b: hook — solo i prompt dell'utente aggiornano .lastcmd; transcript finto
D=$(mktemp -d); TR="$D/tr.jsonl"
printf '%s\n' '{"promptId":"p-h","type":"user","origin":{"kind":"human"},"promptSource":"typed"}' \
              '{"promptId":"p-tn","type":"user","origin":{"kind":"task-notification"},"promptSource":"system"}' \
              '{"promptId":"p-peer","type":"user","origin":{"kind":"peer"},"promptSource":"system"}' > "$TR"
hk() {
  rm -f "$HOME/.claude/statusline-state/t-filt.lastcmd"
  printf '%s' "$2" | bash "$CFG/statusline-lastcmd-hook.sh"
  if [ -f "$HOME/.claude/statusline-state/t-filt.lastcmd" ]; then echo "$1: scrive"; else echo "$1: ignora"; fi
}
hk "1 human"               '{"session_id":"t-filt","transcript_path":"'"$TR"'","prompt_id":"p-h","prompt":"ciao"}'
hk "2 task-notification"   '{"session_id":"t-filt","transcript_path":"'"$TR"'","prompt_id":"p-tn","prompt":"<task-notification>\n<task-id>x</task-id>"}'
hk "3 peer"                '{"session_id":"t-filt","transcript_path":"'"$TR"'","prompt_id":"p-peer","prompt":"<agent-message from=\"a1\">"}'
hk "4 subagent"            '{"session_id":"t-filt","transcript_path":"'"$TR"'","prompt_id":"p-h","agent_id":"a1","agent_type":"Explore","prompt":"ciao"}'
hk "5 human cita agent_id" '{"session_id":"t-filt","transcript_path":"'"$TR"'","prompt_id":"p-h","prompt":"vedi \"agent_id\": \"x\""}'
hk "6 no transcript, tag"  '{"session_id":"t-filt","prompt_id":"p-x","prompt":"\n<agent-message from=\"a1\">"}'
hk "7 no transcript"       '{"session_id":"t-filt","prompt_id":"p-x","prompt":"ciao"}'
rm -rf "$D"

# Test 2: payload completo. Eseguilo DUE volte a qualche secondo di distanza:
# l'orario magenta deve restare IDENTICO tra i due render (e diverso dall'ora di sistema).
# I reset sono relativi all'ora attuale: 5h tra 136,5 minuti (deve mostrare [2h17m]), 7d tra 3 giorni.
NOW=$(date +%s); R5=$((NOW + 137*60 - 30)); R7=$((NOW + 3*86400))
P2='{"session_id":"t-hook","model":{"display_name":"Fable 5"},"effort":{"level":"xhigh"},"cost":{"total_tokens":10800},"context_window":{"used_percentage":45,"remaining_percentage":55},"rate_limits":{"five_hour":{"used_percentage":12,"resets_at":'$R5'},"seven_day":{"used_percentage":67,"resets_at":'$R7'}}}'
printf '%s' "$P2" | bash "$CFG/statusline-command.sh" | cat -v; echo
sleep 3
printf '%s' "$P2" | bash "$CFG/statusline-command.sh" | cat -v; echo
# valore atteso del reset 7d, calcolato con date(1) indipendentemente dallo script (GNU date, altrimenti BSD/macOS)
echo "RESET7D atteso: $(date -d "@$R7" '+%d/%m %H:%M' 2>/dev/null || date -r "$R7" '+%d/%m %H:%M')"

# Test 3: payload minimo
P3='{"session_id":"t-min","model":{"display_name":"Fable 5"}}'
printf '%s' "$P3" | bash "$CFG/statusline-command.sh" | cat -v; echo

# Test 4: velocita'
for i in 1 2 3; do printf '%s' "$P3" | bash "$CFG/statusline-command.sh" >/dev/null; done
time (printf '%s' "$P3" | bash "$CFG/statusline-command.sh" >/dev/null)
time (for i in $(seq 1 20); do printf '%s' "$P3" | bash "$CFG/statusline-command.sh" >/dev/null; done)

# Test 5: reset 7d tra 23h59m, 24h esatte, 24h01m, 48h (countdown / countdown / tomorrow / GG/MM)
NOW=$(date +%s)
for OFF in $((23*3600 + 59*60)) 86400 $((86400 + 60)) 172800; do
  P5='{"session_id":"t-min","model":{"display_name":"Fable 5"},"rate_limits":{"seven_day":{"used_percentage":10,"resets_at":'$((NOW + OFF))'}}}'
  printf '%s' "$P5" | bash "$CFG/statusline-command.sh" | cat -v; echo
done
echo "DOMANI+1m atteso: $(date -d "@$((NOW + 86460))" '+%H:%M' 2>/dev/null || date -r "$((NOW + 86460))" '+%H:%M')   DOPODOMANI atteso: $(date -d "@$((NOW + 172800))" '+%d/%m %H:%M' 2>/dev/null || date -r "$((NOW + 172800))" '+%d/%m %H:%M')"

# Test 6: notifiche degli aggiornamenti (file di stato finti)
printf '7 %s\n' "$(date +%s)" > "$HOME/.claude/statusline-state/update.installed"
printf '8\n' > "$HOME/.claude/statusline-state/update.available"
printf '%s' "$P3" | bash "$CFG/statusline-command.sh" | cat -v; echo
rm -f "$HOME/.claude/statusline-state/update.installed" "$HOME/.claude/statusline-state/update.available"

rm -rf "$TH"
```

Poi, con la HOME vera (Test 7, l'updater installato; serve Internet; Test 8, la skill):

```bash
bash '<cfgDir in slash avanti>/statusline-update.sh' --check
cat '<cfgDir in slash avanti>/statusline-version'
grep -n -e '^name:' -e 'statusline-update.sh" --apply' '<cfgDir in slash avanti>/skills/statusline-update/SKILL.md'
```

### Output atteso, byte per byte

Test 2 (`<ORA>` = l'orario scritto dal Test 1, identico nei due render; `<RESET7D>` = la riga `RESET7D atteso` stampata dal test):

```
^[[96mFable 5 [xhigh]^[[0m |^[[0m tok:^[[97m10.8k^[[0m ctx:^[[92m45%^[[0m |^[[0m 5h:^[[92m12%^[[0m [2h17m] 7d:^[[93m67%^[[0m [reset <RESET7D>] |^[[0m last cmd: ^[[95m<ORA>^[[0m
```

Test 3:

```
^[[96mFable 5^[[0m |^[[0m tok:-- ctx:-- |^[[0m last cmd: ^[[95m--:--:--^[[0m
```

Test 5 (`<DOMANI+1m>` e `<DOPODOMANI>` = i valori `DOMANI+1m atteso` e `DOPODOMANI atteso` stampati dal test):

```
^[[96mFable 5^[[0m |^[[0m tok:-- ctx:-- |^[[0m 7d:^[[92m10%^[[0m [23h59m] |^[[0m last cmd: ^[[95m--:--:--^[[0m
^[[96mFable 5^[[0m |^[[0m tok:-- ctx:-- |^[[0m 7d:^[[92m10%^[[0m [24h00m] |^[[0m last cmd: ^[[95m--:--:--^[[0m
^[[96mFable 5^[[0m |^[[0m tok:-- ctx:-- |^[[0m 7d:^[[92m10%^[[0m [reset tomorrow <DOMANI+1m>] |^[[0m last cmd: ^[[95m--:--:--^[[0m
^[[96mFable 5^[[0m |^[[0m tok:-- ctx:-- |^[[0m 7d:^[[92m10%^[[0m [reset <DOPODOMANI>] |^[[0m last cmd: ^[[95m--:--:--^[[0m
```

Test 6 (`cat -v` mostra la freccia `↑` come `M-bM-^FM-^Q`):

```
^[[96mFable 5^[[0m |^[[0m tok:-- ctx:-- |^[[0m last cmd: ^[[95m--:--:--^[[0m |^[[0m v7 installed |^[[0m ^[[97mM-bM-^FM-^Qv8^[[0m
```

Test 7:

```
La statusline è aggiornata: versione <N>.
version=<N>
setup=<S>
skip=0
```

Test 8 (`<CFG>` = la cartella di configurazione come la scrive Windows, es. `C:/Users/<utente>/.claude`; su Linux,
WSL e macOS il percorso normale):

```
2:name: statusline-update
15:   bash "<CFG>/statusline-update.sh" --apply
```

Criteri di accettazione:
- Test 1: `exit=0`, **nessun output su stdout**, file `.lastcmd` con l'ora corrente
- Test 1b: esattamente queste sette righe e nient'altro (l'hook non stampa mai nulla): `1 human: scrive`, `2 task-notification: ignora`, `3 peer: ignora`, `4 subagent: ignora`, `5 human cita agent_id: scrive`, `6 no transcript, tag: ignora`, `7 no transcript: scrive`. Ogni riga arriva in una frazione di secondo (le righe 6 e 7 non hanno transcript, quindi non aspettano)
- Test 2: match esatto con la stringa sopra; orario **congelato** tra i due render; `[2h17m]` in entrambi i render; `<RESET7D>` uguale al valore calcolato con `date` e nell'ora **locale** (su Windows confrontala con `Get-Date` in PowerShell più 3 giorni): se è sfasata di una o più ore, Git Bash non sta usando il fuso di Windows (controlla `echo $TZ`)
- Test 3: match esatto; nessuna parentesi effort, segmento `5h/7d` interamente assente, nessun errore su stderr
- Test 4: render singolo **< 0,20 s** (atteso ~0,08 s). Se supera 0,5 s: probabile CRLF negli script, oppure stai eseguendo sotto WSL invece di Git Bash (Passo 0b)
- Test 5: match esatto delle quattro righe (`[23h59m]`, `[24h00m]`, `tomorrow` un minuto dopo l'ora attuale, poi la data di dopodomani). Non eseguirlo tra le 23:59 e mezzanotte (lì "ora + 24h01m" cade già dopodomani) né a cavallo di un cambio dell'ora legale (notte tra sabato e l'ultima domenica di marzo/ottobre): le righe attese cambiano, pur restando corretto lo script
- Test 6: match esatto
- Test 7: `--check` dice che la statusline è aggiornata alla versione appena installata; `statusline-version` ha la stessa versione e `skip=0`. Se invece risponde `Aggiornamento non riuscito: manifest non scaricabile…`, il computer non raggiunge `raw.githubusercontent.com` (rete, proxy, firewall): l'installazione è a posto, ma gli aggiornamenti automatici lì non arriveranno. Dillo all'utente
- Test 8: le due righe, con il percorso dell'updater di questa macchina. Se il file manca, l'installazione del Passo 3 non è andata in fondo

## Passo 6. Pulizia e resoconto

- Se `RELEASE_DIR` è la cartella temporanea creata da `install.md`, cancellala. Se è `<cfgDir>\statusline-staging\<N>`,
  cancella quella cartella: i file ormai sono installati.
- Di' all'utente, in breve:
  - cosa è stato fatto: nuova installazione, migrazione o aggiornamento, e la versione;
  - i backup creati: `settings.json.bak-*` e `statusline-backup\`;
  - che gli aggiornamenti arrivano da soli. Con `statusline-update.ask` nella cartella di configurazione riceve solo
    la notifica `↑v<N>`, e l'aggiornamento lo chiede scrivendo "aggiornati la statusline" o `/statusline-update`;
    con `statusline-update.stop` nessun controllo;
  - quando serve un riavvio della sessione (vedi le Note);
  - che per 30 secondi in fondo alla statusline compare `| v<N> installed`.
- **Ultimo comando, subito prima del resoconto:** rinnova la notifica `| v<N> installed`. Quella scritta al Passo 3
  è già scaduta, perché dura 30 secondi e la procedura ne richiede di più:

  ```powershell
  & $bash -c "bash '$cfgU/statusline-update.sh' --notify-installed"
  ```

  Atteso: `Notifica attiva per 30 secondi: | v<N> installed`.

## Passo 7. Tornare indietro e disinstallare

Per tornare alla **versione precedente** (non disinstalla):

```bash
bash '<cfgDir in slash avanti>/statusline-update.sh' --rollback
```

La versione tolta non viene reinstallata da sola: solo con `--apply`, oppure quando ne esce una più recente.

Per **disinstallare** del tutto e riportare la macchina come prima:

```powershell
# 1) settings.json: ripristina il backup piu' recente. Se dopo l'installazione l'utente ha cambiato altro in
#    settings.json, togli invece solo le voci della statusline: statusLine e le voci di UserPromptSubmit e
#    SessionStart con i comandi statusline-*.sh
$sj = Join-Path $cfgDir 'settings.json'
$bak = Get-ChildItem "$sj.bak-*" | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($bak) { Copy-Item $bak.FullName $sj -Force; "ripristinato $($bak.Name)" }

# 2) rimuovi script, versione, chiave, backup e staging dell'updater
foreach ($f in @('statusline-command.sh','statusline-lastcmd-hook.sh','statusline-update.sh','statusline-version','statusline-allowed-signers')) {
  Remove-Item (Join-Path $cfgDir $f) -ErrorAction SilentlyContinue
}
Remove-Item (Join-Path $cfgDir 'statusline-backup'), (Join-Path $cfgDir 'statusline-staging'), (Join-Path $cfgDir 'skills\statusline-update') -Recurse -Force -ErrorAction SilentlyContinue
# statusline-update.ask / .stop sono dell'utente: chiedi prima di toglierli

# 3) rimuovi la cartella di stato
Remove-Item (Join-Path $env:USERPROFILE '.claude\statusline-state') -Recurse -Force -ErrorAction SilentlyContinue

# 4) rimuovi la variabile, se l'avevi impostata
[Environment]::SetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH', $null, 'User')

# 5) se avevi aggiunto Git\bin al PATH utente, togli quella voce
$u = [Environment]::GetEnvironmentVariable('Path','User') -split ';' | Where-Object { $_ -and $_ -notlike '*\Git\bin' }
[Environment]::SetEnvironmentVariable('Path', ($u -join ';'), 'User')
```

Git for Windows, se lo hai installato tu, si disinstalla da *App e funzionalità*. PortableGit basta cancellare la cartella.

---

## Appendice: Linux, WSL e macOS

Gli script sono **gli stessi file**, byte per byte: nessuna variante per sistema operativo. Cambia solo l'installazione, molto più semplice:

- **WSL**: Claude Code installato *dentro* WSL è a tutti gli effetti Linux, con la sua configurazione in
  `/home/<utente>/.claude`. Si riconosce con `grep -qi microsoft /proc/version`. Un'installazione in WSL e una su
  Windows sono **indipendenti**, ognuna con i suoi file e i suoi aggiornamenti. Installa sempre nell'ambiente in cui
  gira la sessione di Claude Code che sta eseguendo questa procedura: mai da WSL nella `.claude` di Windows né viceversa.
- **Salta i Passi 0b, 1 e 2**: niente Git Bash, si usano la `bash` e l'`awk` di sistema (su macOS vanno bene la `/bin/bash` 3.2 e l'awk di serie; su Linux mawk o gawk).
- **Strumenti (Passo 0d)**: stessi comandi, in un terminale. macOS ha già tutto (`shasum` al posto di `sha256sum`). Su
  Linux/WSL minimali possono mancare `curl` e `ssh-keygen`: **chiedi all'utente** prima di installarli (es.
  `sudo apt install curl openssh-client`).
- **Config dir**: `${CLAUDE_CONFIG_DIR:-$HOME/.claude}`.
- **Passo 3**:

  ```bash
  cfg=${CLAUDE_CONFIG_DIR:-$HOME/.claude}; rel='<RELEASE_DIR>'
  mkdir -p "$cfg"
  cp "$rel/statusline-update.sh" "$cfg/.statusline-update.setup.sh" && bash "$cfg/.statusline-update.setup.sh" --install "$rel"
  rc=$?; rm -f "$cfg/.statusline-update.setup.sh"; echo "exit=$rc"
  ```

- **settings.json**: stesse chiavi e stesse regole di merge del Passo 4, con percorso assoluto, es. `"bash /home/<utente>/.claude/statusline-command.sh"` su Linux e WSL o `"bash /Users/<utente>/.claude/statusline-command.sh"` su macOS (stessa cosa per i due hook). Valida il JSON dopo la modifica (`python3 -m json.tool settings.json`, oppure `plutil -lint settings.json` su macOS).
- **Verifica**: i comandi del Passo 5 vanno eseguiti tali e quali in un terminale, con `CFG` uguale alla config dir; output atteso e criteri di accettazione identici.
- **Passo 6**: stesso resoconto; l'ultimo comando è `bash "$cfg/statusline-update.sh" --notify-installed`.
- **Disinstallazione**: ripristina il backup di settings.json (o togli le tre voci), rimuovi i tre script, `statusline-version`, `statusline-allowed-signers`, `statusline-backup/`, `statusline-staging/`, `skills/statusline-update/` e `~/.claude/statusline-state`.

---

## Note e trappole (imparate sul campo)

- **`Get-Command bash` NON è un test di presenza di Git Bash.** Su una macchina con WSL restituisce `C:\Windows\System32\bash.exe`. Discrimina sempre con `uname -o` (`Msys` = Git Bash, `GNU/Linux` = WSL). Claude Code di suo non cade in questa trappola — non guarda mai in System32 — ma chi esegue i test a mano sì.
- **Git in posizione non standard = statusline muta.** Claude Code cerca solo le due `Program Files` più una derivazione dalla posizione di `git`. Installazioni per-utente, Scoop, PortableGit e il Git incluso in GitHub Desktop non vengono trovati: serve `CLAUDE_CODE_GIT_BASH_PATH`, che deve puntare al **file** `bash.exe` (il nome del file viene controllato), non alla cartella radice.
- **Non reinstallare Git for Windows su una macchina che ce l'ha già.** La riga di comando silenziosa del Passo 1a fissa componenti e opzioni (`PathOption`, `CRLFOption`, `EnableSymlinks`) e sovrascriverebbe le scelte dell'utente. Se serve bash e Git c'è ma è incompleto, usa PortableGit affiancato.
- **NON aggiungere esclusioni Defender per la cartella di Git.** È il primo consiglio che si trova in giro per velocizzare Git Bash, ed è misurabilmente inutile: aggiungendo l'esclusione su una VM VMware a 4 vCPU il render è passato da 0,845 s a 0,829 s, cioè rumore di misura. Il motivo: il costo è nella creazione dei processi (emulazione `fork()` di Cygwin + `CreateProcess`), non nella scansione antivirus — misurato `fork` puro 6,7 ms, exec di un binario MSYS 11,8 ms, exec di un binario **nativo** Windows 17,0 ms (più lento del MSYS, quindi l'antivirus non è nel percorso critico). L'esclusione è un costo di sicurezza a beneficio zero: la soluzione è ridurre il numero di processi, ed è esattamente ciò che fa la variante awk.
- **Approvazione hook**: quando settings.json viene modificato, Claude Code può chiedere all'utente di rivedere/approvare i nuovi hook (menu `/hooks`). Nell'installazione di riferimento l'hook è risultato attivo **senza riavvio**, ma non dare per scontato che sia sempre così: a fine setup dillo esplicitamente all'utente e suggerisci comunque un riavvio della sessione se la statusline non compare. L'hook `SessionStart` parte per definizione solo dalla sessione successiva. Se hai impostato `CLAUDE_CODE_GIT_BASH_PATH`, il riavvio è **necessario**.
- Finché l'utente non invia il primo comando in una sessione (o finché l'hook non è approvato), l'orario magenta mostra `last cmd: --:--:--`: è il comportamento previsto.
- **`UserPromptSubmit` ≠ "l'utente ha scritto".** L'hook parte per ogni prompt che Claude Code sottomette al modello, compresi quelli che genera da solo: la notifica di fine di un comando o di un agente in background (`<task-notification>…`), il resoconto di un subagent (`<agent-message …>`), i wakeup programmati (`/loop`, task schedulati), le ripartenze automatiche e i messaggi di altre sessioni. L'input dell'hook non dice chi ha mandato il prompt; lo dice il transcript, sul record del prompt: `"origin":{"kind":"human"}` per i prompt dell'utente, digitati o messi in coda, e altro per quelli di sistema (`task-notification`, `peer`, `scheduled`, `system`, …). Verificato su Claude Code 2.1.332: il record è già nel transcript quando l'hook parte; lo script aspetta comunque fino a ~3 s, cosa che non rallenta nessuno perché l'hook è `async`. Se il transcript non risponde, lo script ripiega sui tag d'apertura noti (`<task-notification>`, `<agent-message …>`) e nel dubbio scrive: un prompt vero non va mai perso. Gli altri prompt di sistema (wakeup programmati, ripartenze automatiche) in quel caso tornerebbero a spostare `last cmd`.
- L'hook gira una volta per prompt inviato, non una volta per secondo: i suoi 4–5 processi (`cat`, `date`, `sed`, `grep`, `mkdir`) non sono un problema.
- Le percentuali `ctx`/`5h`/`7d`, l'effort e i token dipendono dai campi che la versione installata di Claude Code passa sullo stdin: se un campo manca, il segmento si degrada (`--`) o si omette da solo.
- **Non modificare i colori**: sono scelti per essere leggibili sia su console nera sia su PowerShell con sfondo blu.
- Il `find ... -mtime +2 -delete` che pulisce i file di stato vecchi resta l'unico processo esterno oltre ad awk, e costa ~18 ms. È voluto: sta comodamente nel budget.
- **Updater: file e stato.** Nella cartella di configurazione: `statusline-update.sh`, `statusline-version` (versione e `setup` installati; `skip` = versione tolta con `--rollback`), `statusline-allowed-signers` (chiave pubblica delle release), `statusline-backup/` (versione precedente), `statusline-staging/` (release scaricate in attesa del setup), `skills/statusline-update/SKILL.md` (la skill che
  dice a Claude come aggiornare: la scrive l'updater, non va modificata a mano). In `statusline-state/`: `update.last-check`, `update.lock`, `update.available`, `update.installed` e `update.log`, con l'esito dell'ultimo controllo: è il primo posto da guardare se un computer non si aggiorna.
- **Updater: comandi.** `--check` (controlla e riferisce, non cambia niente), `--apply` (installa ciò che è disponibile), `--rollback` (torna alla versione precedente), `--install <cartella>` (usato dal Passo 3), `--notify-installed` (rimostra `| v<N> installed` per 30 secondi, usato alla fine del Passo 6). `--check` e `--apply` ignorano il limite dei 10 minuti e i file `.ask`/`.stop`.
- **Updater: rete.** Scarica da `raw.githubusercontent.com` (niente API GitHub, niente limiti per IP). Un proxy si configura con le variabili `HTTPS_PROXY`/`https_proxy`: un proxy impostato solo nelle opzioni di Windows (PAC/WinINET) non viene visto, e lì gli aggiornamenti falliscono in silenzio.
- **Updater: fiducia.** Un aggiornamento si installa solo se il manifest è firmato con la chiave fissata in `statusline-allowed-signers`. Questa procedura invece, lanciata dall'utente, si fida della chiave che arriva con la release e la fissa: è la regola della fiducia al primo uso.
- **PowerShell 5.1**: `if` come espressione, l'operatore ternario `?:`, `??` e `-AsHashtable` NON esistono, e `&&`/`||` non sono operatori di catena (`A; if ($?) { B }`). Ogni chiamata è una shell nuova: le modifiche a `$env:PATH` non sopravvivono tra le chiamate, quindi nei test usa sempre il percorso completo di `bash.exe`. Le virgolette doppie dentro un argomento passato a `bash -c` vengono rovinate da PowerShell 5.1: dentro `bash -c "…"` usa solo apici singoli, come nei comandi di questa procedura.
- Basta un **awk POSIX**: lo script usa solo `match()` con regex dinamiche, `[[:space:]]`, `getline < file`, `split()` e `gsub(/\r/,...)`. Verificato con gawk 5.2 (Git for Windows include gawk 5.x), mawk 1.3.4 e BWK awk 20231127 (la famiglia dell'awk di macOS): output identico byte per byte. Le notifiche degli aggiornamenti, aggiunte dopo, usano solo `getline`, `split()` e regex semplici, e finora sono state provate solo con gawk. **Non aggiungere funzioni specifiche di gawk** (`systime`, `strftime`, `gensub`, `asort`, ...): l'awk di macOS non le ha, si ferma con `calling undefined function` e la statusline resta vuota. Per questo l'orologio dei reset sta nella parte bash dello script.
- La parte bash è scritta per bash 3.2 (la `/bin/bash` di macOS): niente array associativi, `mapfile` o `${var,,}`; il ramo di ripiego per bash 3.2 è stato verificato simulando l'assenza dei builtin e il `date` BSD, non su un Mac reale. Con bash ≥ 5 (Git Bash, Linux) non lancia processi in più: ora attuale da `EPOCHSECONDS`, data del reset da `printf '%(...)T'`. Con bash 3.2 usa `date +%s` e, per ogni data da formattare (funzione `fmt_epoch`), `date -d` (GNU) oppure `date -r` (BSD). Il 7d oltre le 24 ore ne formatta tre (il reset, l'ora attuale e la data di domani per `today`/`tomorrow`): su macOS, dove il primo tentativo `date -d` fallisce, sono fino a 7 processi in più, comunque irrilevanti lì. Entro le 24 ore il 7d usa il countdown (funzione `fmt_left`, condivisa con la 5h), solo aritmetica di bash: nessuna data da formattare. Il payload viene letto con il builtin `read -d ''` invece che con `cat`. Le stesse regole valgono per l'updater.
