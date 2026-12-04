#!/usr/bin/env bash
# statusline 3
# Updater of the Claude Code status line (statusline-command.sh, the
# UserPromptSubmit hook statusline-lastcmd-hook.sh and this file), from the
# public repository https://github.com/PublioPapinioStazio/ClaudeCodeStatusline
#
#   --hook      run by the SessionStart hook (startup|resume, async). At most
#               one check every CHECK_INTERVAL seconds per machine. A new
#               version is installed by itself, unless the config dir holds
#               statusline-update.ask (only announce it) or
#               statusline-update.stop (no check at all). Prints nothing: the
#               output of an async hook does not reach Claude.
#   --check     check now and report; changes nothing
#   --apply     check now and install what is available (asked by the user)
#   --rollback  go back to the version saved before the last update; that
#               version is then no longer installed by itself
#   --install DIR
#               install the release unpacked in DIR (used by setup.md, i.e.
#               asked by the user): its own allowed_signers is trusted and
#               pinned, then the same checks and the same swap as an update
#   --notify-installed
#               show "v<N> installed" again, for 30 s from now: setup.md runs
#               it as its last step, since the one written by --install
#               expires while the procedure is still going on
#
# Every run (any mode, .stop included) also keeps the personal skill
# <config dir>/skills/statusline-update/SKILL.md in place: its description is in
# the context of every Claude Code session, so a request like "aggiornati la
# statusline" (or /statusline-update) tells Claude to run --apply.
#
# Nothing is installed before the release is verified: signature of the
# manifest (ssh-keygen -Y verify, public key pinned by setup.md), SHA-256 of
# every file, bash -n, and a self-test of the status line and of the hook.
# A version whose "setup" is higher than the installed one also changes
# settings.json: it is never installed here, only staged and announced, and
# setup.md installs it when the user asks.
#
# Same file on Windows (Git Bash), Linux, WSL and macOS: bash 3.2 to 5.x, no
# GNU-only options; times are epochs kept inside files and read by builtins.
#
# STATUSLINE_UPDATE_BASE overrides the download base URL (tests only: the
# signature check still applies).
#
# The whole program is one compound command, parsed before it runs: an update
# can replace this very file while it executes.

{
REPO_BASE=${STATUSLINE_UPDATE_BASE:-https://raw.githubusercontent.com/PublioPapinioStazio/ClaudeCodeStatusline}
BRANCH=main
CHECK_INTERVAL=600      # seconds between two automatic checks, per machine
LOCK_STALE=300          # a lock older than this was left by a dead process
LOCK_WAIT=60            # --check/--apply/--rollback wait this long for a lock
NET_TIMEOUT=20          # seconds per download
SIG_NAMESPACE=statusline
SIG_PRINCIPAL=statusline-release
SCRIPTS="statusline-command.sh statusline-lastcmd-hook.sh statusline-update.sh"
REQUIRED="$SCRIPTS allowed_signers setup.md selftest/payload.json selftest/expected.txt"

# ---- small helpers ----------------------------------------------------------

# unsigned decimal without leading zeros ($((...)) would read "08" as octal)
is_uint() { case $1 in 0) return 0 ;; ''|0*|*[!0-9]*) return 1 ;; esac; [ ${#1} -le 12 ]; }

# read_first VAR FILE: first line of FILE (CR stripped) into VAR, "" if none
read_first() {
  local _l=""
  [ -f "$2" ] && IFS= read -r _l < "$2"
  _l=${_l%$'\r'}
  printf -v "$1" '%s' "$_l"
}

# say TEXT: message for a person (or for Claude); silent in --hook mode
say() { [ "$MODE" = --hook ] || printf '%s\n' "$1"; }

# note TEXT: one-line log of the last run, for diagnosis
note() { printf '%s %s %s\n' "$NOW" "$MODE" "$1" > "$STATE_DIR/update.log" 2>/dev/null; }

clock() { printf -v "$1" '%s' "${EPOCHSECONDS:-$(date +%s)}"; }

fetch() {   # URL FILE
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --max-time "$NET_TIMEOUT" -o "$2" "$1" 2>/dev/null
  elif command -v wget >/dev/null 2>&1; then
    wget -q -T "$NET_TIMEOUT" -O "$2" "$1" 2>/dev/null
  else
    return 2
  fi
}

sha256_of() {   # VAR FILE
  local _o=""
  if command -v sha256sum >/dev/null 2>&1; then _o=$(sha256sum "$2" 2>/dev/null)
  elif command -v shasum >/dev/null 2>&1; then _o=$(shasum -a 256 "$2" 2>/dev/null)
  fi
  _o=${_o%% *}
  _o=${_o#\\}
  printf -v "$1" '%s' "$_o"
}

# ---- installed version ------------------------------------------------------
# statusline-version: version=<N>, setup=<N>, skip=<N> (a version given up by
# --rollback: not installed again by itself, not announced)

read_installed() {
  I_VERSION=0; I_SETUP=0; I_SKIP=0
  local k v
  [ -f "$VERSION_FILE" ] || return 0
  while IFS='=' read -r k v || [ -n "$k" ]; do
    v=${v%$'\r'}
    is_uint "$v" || continue
    case $k in
      version) I_VERSION=$v ;;
      setup)   I_SETUP=$v ;;
      skip)    I_SKIP=$v ;;
    esac
  done < "$VERSION_FILE"
}

write_installed() {   # VERSION SETUP SKIP
  printf 'version=%s\nsetup=%s\nskip=%s\n' "$1" "$2" "$3" > "$VERSION_FILE.new.$$" &&
    mv -f "$VERSION_FILE.new.$$" "$VERSION_FILE"
}

# ---- lock and throttle --------------------------------------------------------

# The lock is a file created with noclobber (O_EXCL: only one process can
# create it) holding the epoch it was taken at, written by the same builtin
# redirection: no window in which it exists without its time.
lock_create() {
  local rc
  set -C
  { printf '%s\n' "$NOW" > "$LOCK"; } 2>/dev/null
  rc=$?
  set +C
  [ "$rc" = 0 ] && HAVE_LOCK=1
  return $rc
}

lock_take() {
  local since=""
  lock_create && return 0
  read_first since "$LOCK"
  is_uint "$since" || return 1          # being written right now: not stale
  if [ "$since" -gt "$NOW" ] || [ $((NOW - since)) -gt "$LOCK_STALE" ]; then
    # left by a dead process: move it away atomically (one process wins)
    mv -f "$LOCK" "$LOCK.stale.$$" 2>/dev/null && rm -f "$LOCK.stale.$$"
    lock_create && return 0
  fi
  return 1
}

lock_wait() {   # for the commands a person runs: wait for a running check
  local i=0
  while ! lock_take; do
    i=$((i + 1))
    [ "$i" -ge "$LOCK_WAIT" ] && return 1
    sleep 1
    clock NOW
  done
  return 0
}

cleanup() {
  [ -n "$WORK" ] && rm -rf "$WORK"
  [ "$HAVE_LOCK" = 1 ] && rm -f "$LOCK"
  HAVE_LOCK=0
}

throttled() {
  local last=""
  read_first last "$LAST_CHECK"
  is_uint "$last" || return 1
  [ "$last" -le "$NOW" ] && [ $((NOW - last)) -lt "$CHECK_INTERVAL" ]
}

# ---- manifest ------------------------------------------------------------------
# manifest (LF): "version=<N>", "setup=<N>", one "sha256 <hash> <path>" per file
# of the release, "#" comments. Signed: manifest.sig. Lines this version does
# not know are skipped, so that a later manifest format still reaches the
# updaters already installed: never drop a file of REQUIRED from a release.

parse_manifest() {
  M_VERSION=""; M_SETUP=""; M_FILES=""
  local line kind hash path re_hash re_path
  re_hash='^[0-9a-f]{64}$'
  re_path='^[A-Za-z0-9_-][A-Za-z0-9._-]*(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$'
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    case $line in
      ''|'#'*) ;;
      version=*) M_VERSION=${line#version=} ;;
      setup=*)   M_SETUP=${line#setup=} ;;
      'sha256 '*)
        read -r kind hash path <<<"$line"
        [[ $hash =~ $re_hash ]] || return 1
        [[ $path =~ $re_path ]] || return 1
        M_FILES="$M_FILES$hash $path
" ;;
      *) ;;
    esac
  done < "$1"
  is_uint "$M_VERSION" && is_uint "$M_SETUP" && [ "$M_SETUP" -le "$M_VERSION" ] || return 1
  for path in $REQUIRED; do
    case "
$M_FILES" in *" $path
"*) ;; *) return 1 ;; esac
  done
  return 0
}

# latest_version: the manifest on the main branch, only for its version number
# (one request when there is nothing new). Unsigned on purpose: what it says
# can at most make us skip a check (nothing older than the installed version is
# ever installed) or point at a tag, whose own manifest must be signed.
latest_version() {
  local line
  L_VERSION=""
  fetch "$REPO_BASE/$BRANCH/manifest" "$WORK/latest" ||
    { ERR="manifest non scaricabile (rete assente o repository non raggiungibile)"; return 1; }
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    case $line in version=*) L_VERSION=${line#version=} ;; esac
  done < "$WORK/latest"
  is_uint "$L_VERSION" || { ERR="manifest non valido"; return 1; }
}

# fetch_manifest: manifest and signature of tag v$L_VERSION (immutable URLs: no
# CDN cache can pair a manifest with the signature of another one), verified
# with the pinned key, then parsed
fetch_manifest() {
  fetch "$REPO_BASE/v$L_VERSION/manifest" "$WORK/manifest" &&
    fetch "$REPO_BASE/v$L_VERSION/manifest.sig" "$WORK/manifest.sig" ||
    { ERR="manifest della versione $L_VERSION non scaricabile"; return 1; }
  [ -f "$SIGNERS" ] || { ERR="chiave pubblica assente ($SIGNERS): rieseguire l'installazione"; return 1; }
  command -v ssh-keygen >/dev/null 2>&1 || { ERR="ssh-keygen assente: impossibile verificare la firma"; return 1; }
  ssh-keygen -Y verify -f "$SIGNERS" -I "$SIG_PRINCIPAL" -n "$SIG_NAMESPACE" \
    -s "$WORK/manifest.sig" < "$WORK/manifest" >/dev/null 2>&1 ||
    { ERR="firma del manifest non valida"; return 1; }
  parse_manifest "$WORK/manifest" || { ERR="manifest non valido"; return 1; }
  [ "$M_VERSION" = "$L_VERSION" ] || { ERR="il tag v$L_VERSION contiene la versione $M_VERSION"; return 1; }
}

# ---- release -------------------------------------------------------------------

fetch_release() {   # files of version M_VERSION into $WORK/release
  local hash path sum
  mkdir -p "$WORK/release" || return 1
  while read -r hash path; do
    [ -n "$path" ] || continue
    case $path in */*) mkdir -p "$WORK/release/${path%/*}" ;; esac
    fetch "$REPO_BASE/v$M_VERSION/$path" "$WORK/release/$path" ||
      { ERR="download di $path non riuscito"; return 1; }
    sha256_of sum "$WORK/release/$path"
    [ "$sum" = "$hash" ] || { ERR="hash di $path diverso dal manifest"; return 1; }
  done <<EOF
$M_FILES
EOF
  cp "$WORK/manifest" "$WORK/manifest.sig" "$WORK/release/"
}

validate_release() {   # DIR: syntax, then a self-test with an empty HOME
  local d=$1 f t out exp
  for f in $SCRIPTS; do
    bash -n "$d/$f" 2>/dev/null || { ERR="errore di sintassi in $f"; return 1; }
  done
  t=$(mktemp -d "$WORK/selftest.XXXXXX") || return 1
  out=$(HOME="$t" bash "$d/statusline-command.sh" < "$d/selftest/payload.json" 2>/dev/null)
  exp=$(<"$d/selftest/expected.txt")
  [ -n "$out" ] && [ "$out" = "$exp" ] || { ERR="self-test della statusline non superato"; return 1; }
  out=$(printf '%s' '{"session_id":"selftest","prompt":"selftest"}' |
        HOME="$t" bash "$d/statusline-lastcmd-hook.sh" 2>/dev/null) &&
    [ -z "$out" ] && [ -s "$t/.claude/statusline-state/selftest.lastcmd" ] ||
    { ERR="self-test dell'hook non superato"; return 1; }
  return 0
}

# put FILE (of DIR) in place as TARGET: copy next to it, then rename (atomic)
put() {   # DIR FILE TARGET
  cp "$1/$2" "$CFG_DIR/.$3.new.$$" || return 1
  case $3 in *.sh) chmod +x "$CFG_DIR/.$3.new.$$" 2>/dev/null ;; esac
  mv -f "$CFG_DIR/.$3.new.$$" "$CFG_DIR/$3"
}

# FILES of a release as installed in CFG_DIR (release name -> installed name)
installed_name() {
  case $1 in allowed_signers) printf '%s' statusline-allowed-signers ;; *) printf '%s' "$1" ;; esac
}

install_release() {   # DIR (verified): backup, then swap; the updater goes last
  local d=$1 f t ok=1 done_at
  rm -rf "$BACKUP_DIR.new.$$" && mkdir -p "$BACKUP_DIR.new.$$" || return 1
  for t in $SCRIPTS statusline-allowed-signers statusline-version; do
    if [ -f "$CFG_DIR/$t" ]; then cp -p "$CFG_DIR/$t" "$BACKUP_DIR.new.$$/$t" || return 1; fi
  done
  rm -rf "$BACKUP_DIR" && mv "$BACKUP_DIR.new.$$" "$BACKUP_DIR" || return 1
  for f in statusline-lastcmd-hook.sh statusline-command.sh allowed_signers statusline-update.sh; do
    put "$d" "$f" "$(installed_name "$f")" || { ok=0; break; }
  done
  if [ "$ok" = 0 ]; then
    restore_backup
    ERR="sostituzione dei file non riuscita: ripristinata la versione precedente"
    return 1
  fi
  write_installed "$M_VERSION" "$M_SETUP" 0
  clock done_at
  printf '%s %s\n' "$M_VERSION" "$done_at" > "$STATE_DIR/update.installed"
  rm -f "$AVAILABLE"
  return 0
}

restore_backup() {
  local t
  for t in $SCRIPTS statusline-allowed-signers statusline-version; do
    [ -f "$BACKUP_DIR/$t" ] && put "$BACKUP_DIR" "$t" "$t"
  done
}

# ---- the check -----------------------------------------------------------------

# a version that changes settings.json waits in staging for setup.md
staged_setup() {
  printf '%s setup\n' "$M_VERSION" > "$AVAILABLE"
  say "La versione $M_VERSION cambia la configurazione di Claude Code (settings.json): non si installa con l'updater."
  say "Release già scaricata e verificata in: $SHOW_DIR/statusline-staging/$M_VERSION"
  say "Per installarla: leggi per intero il file setup.md di quella cartella e segui la procedura, con RELEASE_DIR = quella cartella."
  note "staging $M_VERSION (setup $M_SETUP)"
}

check() {   # KIND: auto (hook), check, apply
  local kind=$1 dest
  mkdir -p "$STAGING_DIR" 2>/dev/null
  rm -rf "$STAGING_DIR"/.work.* 2>/dev/null   # left by a dead run (we hold the lock)
  WORK=$(mktemp -d "$STAGING_DIR/.work.XXXXXX") || { ERR="cartella temporanea non creata"; return 1; }
  printf '%s\n' "$NOW" > "$LAST_CHECK"
  latest_version || return 1
  read_installed

  if [ "$L_VERSION" -le "$I_VERSION" ]; then
    rm -f "$AVAILABLE"
    say "La statusline è aggiornata: versione $I_VERSION."
    note "aggiornata $I_VERSION"
    return 0
  fi
  if [ "$kind" != apply ] && [ "$L_VERSION" -le "$I_SKIP" ]; then
    rm -f "$AVAILABLE"
    say "Disponibile la versione $L_VERSION, esclusa dopo un rollback: si installa solo con --apply."
    note "esclusa $L_VERSION"
    return 0
  fi
  fetch_manifest || return 1
  if [ "$kind" = check ]; then
    if [ "$M_SETUP" -gt "$I_SETUP" ]; then
      say "Disponibile la versione $M_VERSION (installata: $I_VERSION): richiede la procedura di setup."
    else
      say "Disponibile la versione $M_VERSION (installata: $I_VERSION)."
    fi
    note "disponibile $M_VERSION"
    return 0
  fi
  # .ask: the signed manifest is enough to announce it; the release is
  # downloaded and verified by --apply, before installing
  if [ "$M_SETUP" -le "$I_SETUP" ] && [ "$kind" = auto ] && [ -f "$CFG_DIR/statusline-update.ask" ]; then
    printf '%s\n' "$M_VERSION" > "$AVAILABLE"
    note "annunciata $M_VERSION"
    return 0
  fi

  dest="$STAGING_DIR/$M_VERSION"
  if [ "$M_SETUP" -gt "$I_SETUP" ] && [ -f "$dest/manifest" ] &&
     [ "$(<"$dest/manifest")" = "$(<"$WORK/manifest")" ]; then
    staged_setup   # already downloaded and verified by an earlier check
    return 0
  fi

  fetch_release || return 1
  validate_release "$WORK/release" || return 1

  if [ "$M_SETUP" -gt "$I_SETUP" ]; then
    rm -rf "$dest" && mv "$WORK/release" "$dest" || { ERR="staging non riuscito"; return 1; }
    staged_setup
    return 0
  fi
  install_release "$WORK/release" || return 1
  rm -rf "$STAGING_DIR"/[0-9]* 2>/dev/null
  say "Installata la versione $M_VERSION della statusline (era la $I_VERSION). È già attiva."
  note "installata $M_VERSION"
  return 0
}

rollback() {
  local bv=0 bs=0 k v
  if [ ! -f "$BACKUP_DIR/statusline-command.sh" ]; then
    say "Nessuna versione precedente salvata: rollback impossibile."
    return 1
  fi
  read_installed
  if [ -f "$BACKUP_DIR/statusline-version" ]; then
    while IFS='=' read -r k v || [ -n "$k" ]; do
      v=${v%$'\r'}
      is_uint "$v" || continue
      case $k in version) bv=$v ;; setup) bs=$v ;; esac
    done < "$BACKUP_DIR/statusline-version"
  fi
  restore_backup
  write_installed "$bv" "$bs" "$I_VERSION"
  rm -f "$AVAILABLE" "$STATE_DIR/update.installed"
  say "Ripristinata la versione $bv. La versione $I_VERSION non verrà reinstallata da sola: solo con --apply, oppure quando ne esce una più recente."
  note "rollback $I_VERSION -> $bv"
  return 0
}

# --install DIR: a release already on disk (install.md download, or staging).
# Run on the user's request, so the key that comes with the release is the one
# trusted (first install, or a lost key); the signature check still catches a
# manifest that does not match its signature.
install_from() {
  local rel=$1 hash path sum
  rel=${rel//\\//}
  rel=$(cd "$rel" 2>/dev/null && pwd) || { ERR="cartella della release non trovata: $1"; return 1; }
  for path in manifest manifest.sig allowed_signers; do
    [ -f "$rel/$path" ] || { ERR="$path assente in $rel"; return 1; }
  done
  command -v ssh-keygen >/dev/null 2>&1 || { ERR="ssh-keygen assente: impossibile verificare la firma"; return 1; }
  ssh-keygen -Y verify -f "$rel/allowed_signers" -I "$SIG_PRINCIPAL" -n "$SIG_NAMESPACE" \
    -s "$rel/manifest.sig" < "$rel/manifest" >/dev/null 2>&1 ||
    { ERR="firma del manifest non valida"; return 1; }
  parse_manifest "$rel/manifest" || { ERR="manifest non valido"; return 1; }
  while read -r hash path; do
    [ -n "$path" ] || continue
    [ -f "$rel/$path" ] || { ERR="$path assente in $rel"; return 1; }
    sha256_of sum "$rel/$path"
    [ "$sum" = "$hash" ] || { ERR="hash di $path diverso dal manifest"; return 1; }
  done <<EOF
$M_FILES
EOF
  mkdir -p "$STAGING_DIR" 2>/dev/null
  WORK=$(mktemp -d "$STAGING_DIR/.work.XXXXXX") || { ERR="cartella temporanea non creata"; return 1; }
  validate_release "$rel" || return 1
  read_installed
  install_release "$rel" || return 1
  case $rel/ in "$STAGING_DIR"/*) ;; *) rm -rf "$STAGING_DIR"/[0-9]* 2>/dev/null ;; esac
  say "Installata la versione $M_VERSION della statusline (prima: $I_VERSION)."
  note "installata $M_VERSION da $rel"
  return 0
}

# ensure_skill: the personal skill that tells Claude how to update the status
# line. Written only when missing or different (local, no network); the path in
# it is this updater's, as Windows shows it under Git Bash (pwd -W), else as is.
ensure_skill() {
  local dir="$CFG_DIR/skills/statusline-update" f text cur="" cfgw
  f=$dir/SKILL.md
  cfgw=$(cd "$CFG_DIR" 2>/dev/null && pwd -W 2>/dev/null) || cfgw=""
  [ -n "$cfgw" ] || cfgw=$CFG_DIR
  IFS= read -r -d '' text <<'SKILL'
---
name: statusline-update
description: Aggiorna la statusline personalizzata di Claude Code. Usala quando l'utente scrive "aggiornati la statusline", "aggiorna la statusline", "installa l'aggiornamento della statusline", quando chiede cosa vuol dire la freccia ↑v<N> in fondo alla statusline, o se la statusline è aggiornata.
---

# Aggiornare la statusline

La statusline personalizzata si aggiorna con il suo updater, `@CFG@/statusline-update.sh`.
In fondo alla statusline `↑v<N>` vuol dire che la versione N è disponibile e aspetta l'utente;
`v<N> installed`, per 30 secondi, che è appena stata installata.

1. Esegui con bash (su Windows è Git Bash, lo strumento Bash di Claude Code):

   ```
   bash "@CFG@/statusline-update.sh" --apply
   ```

2. Riferisci all'utente l'esito, secondo quello che il comando stampa:
   - `Installata la versione N ...`: fatto; per 30 secondi la statusline mostra `| vN installed`.
   - `La statusline è aggiornata: versione N.`: non c'era niente da installare.
   - `La versione N cambia la configurazione di Claude Code ...`: leggi per intero il file `setup.md`
     della cartella indicata e segui quella procedura, con `RELEASE_DIR` uguale a quella cartella.
   - `Aggiornamento non riuscito: ...`: riferisci il motivo all'utente.

Solo se l'utente lo chiede, lo stesso updater ha anche:
- `--check`: dice se c'è una versione nuova, senza installare niente;
- `--rollback`: torna alla versione installata prima dell'ultimo aggiornamento.

Non copiare e non modificare a mano gli script della statusline (`statusline-*.sh`) né `settings.json`.
SKILL
  text=${text//@CFG@/"$cfgw"}
  [ -f "$f" ] && cur=$(<"$f")
  [ "$cur" = "${text%$'\n'}" ] && return 0
  mkdir -p "$dir" 2>/dev/null || return 1
  printf '%s' "$text" > "$f.new.$$" && mv -f "$f.new.$$" "$f"
}

main() {
  MODE=${1:---hook}
  case $MODE in
    --hook|--check|--apply|--rollback|--notify-installed) ;;
    --install) [ -n "${2:-}" ] || { printf 'uso: %s --install CARTELLA\n' "${0##*/}" >&2; return 2; } ;;
    *) printf 'uso: %s [--hook|--check|--apply|--rollback|--install CARTELLA|--notify-installed]\n' "${0##*/}" >&2; return 2 ;;
  esac

  local self=${BASH_SOURCE[0]}
  case $self in */*) SHOW_DIR=${self%/*} ;; *) SHOW_DIR=. ;; esac
  CFG_DIR=$(cd "$SHOW_DIR" 2>/dev/null && pwd) || return 1
  [ "$SHOW_DIR" = . ] && SHOW_DIR=$CFG_DIR
  STATE_DIR="${HOME:-$USERPROFILE}/.claude/statusline-state"
  VERSION_FILE=$CFG_DIR/statusline-version
  SIGNERS=$CFG_DIR/statusline-allowed-signers
  STAGING_DIR=$CFG_DIR/statusline-staging
  BACKUP_DIR=$CFG_DIR/statusline-backup
  LOCK=$STATE_DIR/update.lock
  LAST_CHECK=$STATE_DIR/update.last-check
  AVAILABLE=$STATE_DIR/update.available
  WORK=""; HAVE_LOCK=0; ERR=""
  clock NOW
  mkdir -p "$STATE_DIR" 2>/dev/null
  trap cleanup EXIT
  trap 'exit 1' HUP INT TERM
  # the skill points at the installed updater: only once there is one (a first
  # install writes it after --install succeeds)
  [ -f "$CFG_DIR/statusline-update.sh" ] && ensure_skill 2>/dev/null

  case $MODE in
    --hook)
      if [ -f "$CFG_DIR/statusline-update.stop" ]; then
        rm -f "$AVAILABLE"   # no check and no notification either
        return 0
      fi
      if lock_take; then
        if ! throttled; then
          check auto || note "errore: $ERR"
        fi
        cleanup
      fi
      return 0
      ;;
    --rollback)
      lock_wait || { say "Un altro controllo è in corso: riprova tra poco."; return 1; }
      rollback
      return $?
      ;;
    --notify-installed)
      read_installed
      if [ "$I_VERSION" = 0 ]; then say "Nessuna versione installata."; return 1; fi
      printf '%s %s\n' "$I_VERSION" "$NOW" > "$STATE_DIR/update.installed" || return 1
      say "Notifica attiva per 30 secondi: | v$I_VERSION installed"
      return 0
      ;;
    --install)
      lock_wait || { say "Un altro controllo è in corso: riprova tra poco."; return 1; }
      if ! install_from "$2"; then
        say "Installazione non riuscita: $ERR."
        note "errore: $ERR"
        return 1
      fi
      ensure_skill 2>/dev/null
      return 0
      ;;
    *)
      lock_wait || { say "Un altro controllo è in corso: riprova tra poco."; return 1; }
      if ! check "${MODE#--}"; then
        say "Aggiornamento non riuscito: $ERR. Nessun file è stato modificato."
        note "errore: $ERR"
        return 1
      fi
      return 0
      ;;
  esac
}

main "$@"
exit $?
}
