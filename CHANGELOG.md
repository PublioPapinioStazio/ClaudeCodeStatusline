# Changelog

Una versione per ogni tag `v<N>` del repository. Le versioni segnate **setup** cambiano la configurazione di
Claude Code (`settings.json`): l'updater non le installa da solo, le annuncia (`↑v<N>`) e si installano scrivendo
a Claude "aggiornati la statusline".

## 3

- Nuova skill personale `statusline-update`, installata e tenuta a posto dall'updater: in ogni sessione Claude sa
  come aggiornare la statusline quando glielo chiedi ("aggiornati la statusline") o con il comando
  `/statusline-update`. Sui PC che si aggiornano da soli compare all'avvio di sessione successivo.
- Tolto il messaggio per Claude che l'hook di avvio stampava: da un hook asincrono non arrivava.

## 2

- Dopo un'installazione o una riparazione con `install.md`, la notifica `| v<N> installed` compare alla fine
  della procedura. Prima partiva a metà, quando i file venivano copiati, e i suoi 30 secondi scadevano mentre la
  procedura era ancora in corso. Nuovo comando dell'updater: `--notify-installed`.

## 1 — setup

Prima versione pubblicata dal repository.

- Statusline: modello ed effort, token e contesto, rate limit 5h e 7d con i rispettivi reset, orario dell'ultimo
  comando scritto dall'utente.
- Notifiche degli aggiornamenti in fondo alla riga: `v<N> installed` per 30 secondi dopo un'installazione,
  `↑v<N>` quando una versione aspetta l'utente.
- Aggiornamento automatico con `statusline-update.sh`, lanciato dall'hook `SessionStart` all'avvio e alla ripresa
  di una sessione. Fa al massimo un controllo ogni 10 minuti per computer e verifica firma del manifest, hash e
  self-test prima di installare. Interruttori `statusline-update.ask` (solo notifica) e `statusline-update.stop`
  (nessun controllo).
- Installazione, migrazione dalle installazioni precedenti e riparazione via prompt, da `install.md`.
