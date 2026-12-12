# LocalSendDrop

Plugin per **Dux Shell** (DMS): trascini file o cartelle sull'icona LocalSend nella barra
superiore, scegli un dispositivo LocalSend della rete, confermi e segui il trasferimento.
Funziona con la normale app LocalSend su Android, iOS, Windows, macOS e Linux.

## Come funziona

```
Dux Shell                                   localsend-dropd (servizio utente)
 plugin localSendDrop ─ socket Unix ─────▶  ricerca: multicast 224.0.0.167:53317 + scansione HTTP /24
  icona + DropArea      JSON per riga        invio: protocollo LocalSend v2 (prepare-upload / upload / cancel)
  popup: file → dispositivo → conferma → avanzamento → esito
```

- **Frontend** (`plugin/`): QML che usa solo l'API pubblica dei plugin DMS (`PluginComponent`,
  `qs.Common`, `qs.DCommon.Widgets`, `Quickshell.Io.Socket`). Nessuna logica di rete.
- **Backend** (`backend/localsend_dropd.py`): Python 3, solo libreria standard. Implementa il lato
  *mittente* del [protocollo ufficiale LocalSend v2](https://github.com/localsend/protocol).
  Non apre un server di ricezione: la porta 53317 resta all'app LocalSend, se installata.
  La condivide solo per ascoltare gli annunci multicast (`SO_REUSEPORT`).
- **IPC**: vedi [IPC.md](IPC.md). Versionata: plugin e backend si controllano a vicenda.
- **Identità TLS**: i ricevitori LocalSend chiedono un certificato al mittente (TLS mutuo) e lo
  confrontano con il fingerprint annunciato. Il backend ne genera uno con `openssl` al primo avvio.

## File installati

| Cosa | Dove |
|---|---|
| backend + `lsdrop` | `~/.local/lib/localsend-drop/`, link in `~/.local/bin/lsdrop` |
| servizio | `~/.config/systemd/user/localsend-dropd.service` |
| plugin | `~/.config/dms/plugins/localSendDrop/` (copia) |
| configurazione | `~/.config/localsend-drop/config.toml` (tua, mai sovrascritta) |
| identità TLS | `~/.local/share/localsend-drop/identity/` |
| impostazioni del plugin | `~/.config/dms/plugin_settings.json` (gestite da DMS) |

## Installazione / ripristino dopo una reinstallazione

Requisiti: `python` ≥ 3.11, `openssl`, systemd, Dux Shell ≥ 2.1.0.

```fish
git clone <url-del-tuo-repo> ~/Progetti/localsend-drop
cd ~/Progetti/localsend-drop
./bootstrap.sh install
./bootstrap.sh add-to-bar
```

`add-to-bar` aggiunge l'icona nella sezione centrale della barra superiore, subito dopo
l'orologio. È l'unica modifica a `~/.config/dms/settings.json` e ne fa prima una copia
(`settings.json.bak-localsenddrop-*`). In alternativa: Impostazioni → Dank Bar → aggiungi
"LocalSend Drop" dove preferisci.

## Aggiornamento

```fish
cd ~/Progetti/localsend-drop; git pull; ./bootstrap.sh update
```

Se l'aggiornamento aggiunge o toglie file QML, lo script lo segnala: serve `dms restart`.

## Rimozione

```fish
./bootstrap.sh uninstall
```

Toglie plugin, servizio, backend e l'icona dalla barra. Lascia configurazione e identità TLS
(`~/.config/localsend-drop`, `~/.local/share/localsend-drop`).

## Controlli e test

```fish
./bootstrap.sh status      # requisiti, versioni, servizio, processi, dispositivi
lsdrop devices --scan      # dispositivi trovati
lsdrop send "Pixel 8" foto.jpg cartella/
journalctl --user -u localsend-dropd -f
./bootstrap.sh test        # test end-to-end contro il ricevitore ufficiale localsend-cli
```

I test usano un socket, una cartella e un'identità temporanei, quindi non toccano il servizio
installato.

## Problemi noti

- **Nessun dispositivo trovato**: stessa rete Wi-Fi? Alcune reti (ospiti, aziendali) isolano i
  dispositivi. Aggiungi l'IP in `static_hosts` nel `config.toml`, oppure prova
  `lsdrop add 192.168.1.50`.
- **Firewall**: per inviare servono solo connessioni in uscita. Per essere visti
  dall'app LocalSend la porta 53317 UDP deve accettare il multicast in entrata.
- **Cartelle**: i nomi vengono inviati con il percorso (`cartella/sub/file`), come fa
  `localsend-cli`. È il ricevitore a decidere se ricreare le cartelle o salvare i file in piano.
- Il plugin **non riceve** file: per quello resta l'app LocalSend.

## Compatibilità con gli aggiornamenti di Dux Shell

Il core di DMS non viene mai modificato. Il plugin dichiara `requires_dms` e controlla
all'avvio che il servizio sia installato (`startupCheck`). Usa un solo punto non documentato,
`triggerPopout()` per aprire il popup al rilascio: se sparisse, il plugin mostra un avviso
e il popup si apre con un clic.
