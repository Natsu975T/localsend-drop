# Pubblicare LocalSendDrop nel registro Dux

Il registro è <https://github.com/duxlabs-dev/dux-plugin-registry> (visibile su
<https://plugins.duxlabs.dev/>). Il plugin resta nel tuo repository; nel registro si aggiunge
solo un file JSON con una pull request.

## 1. Repository pubblico

1. Crea su GitHub un repository pubblico `localsend-drop`.
2. In tutti i file sostituisci `<your-github-user>` con il tuo utente GitHub:
   `README.md`, `README.it.md`, `registry/localsenddrop.json`.
3. Se vuoi i commit a tuo nome:
   `git config user.name "…"` e `git config user.email "…"` (poi eventualmente riscrivi
   l'autore dei commit già fatti).
4. `git remote add origin git@github.com:<utente>/localsend-drop.git && git push -u origin main`
5. Controlla che `https://raw.githubusercontent.com/<utente>/localsend-drop/main/screenshots/tab.png`
   si apra: è l'URL dello screenshot nel registro.

## 2. Rileggere il codice

Le regole del registro sull'IA: devi aver letto e provato ogni riga e saperla spiegare, e
dichiarare nella PR che una parte significativa è generata dall'IA. La descrizione della PR
e i commenti vanno scritti da te. Le PR che sembrano output dell'IA non rivisto vengono
chiuse senza revisione.

## 3. Pull request al registro

1. Fork di `duxlabs-dev/dux-plugin-registry`.
2. Copia `registry/localsenddrop.json` in `plugins/<utente>-localsenddrop.json` del fork.
3. Controlli locali, dalla cartella del fork:
   ```sh
   pip install jinja2 requests
   python3 .github/generate.py --validate
   python3 .github/validate_links.py
   ```
4. Commit, push e PR con una breve descrizione scritta da te (cosa fa, che serve il servizio
   `localsend-dropd`, provato su niri/CachyOS, parte generata con l'IA).

## 4. Dopo (facoltativo)

- Traduzioni centralizzate (POEditor): una volta nel registro, una PR che aggiunge
  `"i18n": true` al file JSON, con una nota sul numero di stringhe (~80).
- Uno screenshot migliore: con un dispositivo nella lista e, se possibile, il tema viola
  predefinito e l'interfaccia in inglese.
